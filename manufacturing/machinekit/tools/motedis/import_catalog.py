#!/usr/bin/env python3
"""Import factual product identities and downloads from Motedis's public CAD catalog.

Raw source pages remain in the ignored build cache. No prices, stock claims,
reviews, customer data or marketing descriptions are copied into the catalog.
Use --refresh to fetch sources; normal runs reuse downloaded pages and resume.
--check verifies the checked-in snapshot against cached authoritative pages.
"""
import argparse
import concurrent.futures
import datetime
import hashlib
import html
import json
import math
import pathlib
import re
import time
import urllib.error
import urllib.parse
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[4]
CACHE = ROOT / 'build/motedis-catalog/sources'
OUTPUT = ROOT / 'manufacturing/machinekit/catalogs/motedis.json'
DATA = ROOT / 'manufacturing/machinekit/haxe/src/machinekit/catalog/motedis-catalog.json'
GENERATED = ROOT / 'manufacturing/machinekit/haxe/src/machinekit/catalog/MotedisCatalogData.hx'
BASE = 'https://www.motedis.com/en/cad-database'
OFFLINE = False


def clean(value):
    return ' '.join(html.unescape(re.sub('<[^>]+>', ' ', str(value))).split())


def graph(text):
    result = []
    for data in re.findall(r'<script[^>]*type=["\']application/ld\+json["\'][^>]*>(.*?)</script>', text, re.S | re.I):
        parsed = json.loads(data)
        result.extend(parsed.get('@graph', [parsed]) if isinstance(parsed, dict) else parsed)
    return result


class NotProduct(ValueError): pass


def source(url, refresh=False):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != 'https' or parsed.hostname != 'www.motedis.com': raise ValueError('Unexpected source URL: ' + url)
    path = CACHE / (hashlib.sha256(url.encode()).hexdigest() + '.html')
    failure_path = path.with_suffix('.unavailable.json')
    if failure_path.exists() and not refresh:
        failure = json.loads(failure_path.read_text())
        raise urllib.error.HTTPError(url, failure['status'], 'Previously verified unavailable source', None, None)
    if OFFLINE and not path.exists(): raise FileNotFoundError('Missing cached source for offline check: ' + url)
    if not path.exists() or refresh:
        for attempt in range(3):
            try:
                request = urllib.request.Request(url, headers={'User-Agent':'Materia-Motedis-catalog-import/1.0'})
                data = urllib.request.urlopen(request, timeout=40).read()
                temporary = path.with_suffix('.tmp'); temporary.write_bytes(data); temporary.replace(path)
                if failure_path.exists(): failure_path.unlink()
                break
            except urllib.error.HTTPError as error:
                if error.code in [404, 410]:
                    failure_path.write_text(json.dumps({'url':url, 'status':error.code}))
                    raise
                if attempt == 2: raise
                time.sleep(2 ** attempt)
            except Exception:
                if attempt == 2: raise
                time.sleep(2 ** attempt)
    return path.read_text(encoding='utf-8')


def datasets(text):
    return [row for node in graph(text) for row in node.get('dataset', [])]


def read_product(url, downloads, refresh):
    text = source(url, refresh)
    nodes = graph(text)
    products = [node for node in nodes if node.get('@type') == 'Product']
    if len(products) != 1: raise NotProduct('Expected one Product record: ' + url)
    product = products[0]
    sku = clean(product.get('sku', ''))
    if not sku: raise NotProduct('Missing official SKU: ' + url)
    breadcrumbs = [node for node in nodes if node.get('@type') == 'BreadcrumbList']
    categories = []
    if breadcrumbs:
        trail = breadcrumbs[0].get('itemListElement', [])
        for index, entry in enumerate(trail):
            if index == 0 or index == len(trail) - 1 or entry.get('item') == product.get('url'): continue
            categories.append(clean(entry['name']))
    properties = []
    for prop in product.get('additionalProperty', []):
        name, value = clean(prop.get('name', '')), clean(prop.get('value', ''))
        if name and value and len(value) <= 300:
            fact = {'name':name, 'value':value}
            if fact not in properties: properties.append(fact)
    brand = product.get('brand', {})
    cached_source = CACHE / (hashlib.sha256(url.encode()).hexdigest() + '.html')
    return {'id':'motedis:' + sku, 'supplier':'Motedis', 'sku':sku,
            'articleNumber':clean(product.get('productID', '')), 'mpn':clean(product.get('mpn', '')),
            'name':clean(product['name']), 'brand':clean(brand.get('name', '') if isinstance(brand, dict) else brand),
            'productUrl':product.get('url', url),
            'sourceSha256':hashlib.sha256(cached_source.read_bytes()).hexdigest(),
            'retrievedAt':datetime.datetime.fromtimestamp(cached_source.stat().st_mtime, datetime.timezone.utc).isoformat(),
            'categories':categories, 'properties':properties,
            'downloads':sorted(downloads, key=lambda item:item['url'])}


def main():
    global OFFLINE
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--refresh', action='store_true')
    parser.add_argument('--check', action='store_true')
    parser.add_argument('--workers', type=int, default=2, choices=[1,2,3,4])
    options = parser.parse_args()
    OFFLINE = options.check
    if options.refresh and options.check: parser.error('--refresh and --check are mutually exclusive')
    CACHE.mkdir(parents=True, exist_ok=True)
    first = source(BASE, options.refresh)
    paginations = [node['pagination'] for node in graph(first) if 'pagination' in node]
    if len(paginations) != 1: raise ValueError('Missing catalog pagination')
    pagination = paginations[0]; count = math.ceil(pagination['totalItems'] / pagination['perPage'])
    def page(number): return first if number == 1 else source(BASE + '?page=' + str(number), options.refresh)
    with concurrent.futures.ThreadPoolExecutor(max_workers=options.workers) as pool: pages = list(pool.map(page, range(1, count + 1)))
    listings = [row for page_text in pages for row in datasets(page_text)]
    observed = sum(len(re.findall(r'<h2 class="cd-h2">', page_text)) for page_text in pages)
    empty_pages = sum(not datasets(page_text) for page_text in pages)
    print(f"Index audit: {count} pages checked; site declares {pagination['totalItems']}, observed {observed} file rows, {len(listings)} parsed download rows, {empty_pages} empty pages", flush=True)
    by_url = {}
    for row in listings:
        url = row['url']
        if urllib.parse.urlsplit(url).path.rstrip('/') in ['', '/en']: continue
        downloads = by_url.setdefault(url, {})
        for item in row.get('distribution', []):
            link = item['contentUrl']
            downloads[link] = {'url':link, 'format':item.get('encodingFormat') if isinstance(item.get('encodingFormat'), str) else '', 'size':clean(item.get('contentSize') or '')}
    print(f'Official catalog: {len(listings)} download listings, {len(by_url)} product pages', flush=True)
    results, unavailable = [], []
    def product(entry):
        try: return read_product(entry[0], list(entry[1].values()), options.refresh)
        except urllib.error.HTTPError as error:
            if error.code not in [404, 410]: raise
            return {'unavailableUrl':entry[0], 'reason':'HTTP ' + str(error.code)}
        except NotProduct as error:
            return {'unavailableUrl':entry[0], 'reason':str(error)}
    with concurrent.futures.ThreadPoolExecutor(max_workers=options.workers) as pool:
        for row in pool.map(product, sorted(by_url.items())):
            if 'unavailableUrl' in row: unavailable.append(row)
            else: results.append(row)
            processed = len(results) + len(unavailable)
            if processed % 25 == 0: print(f'Product pages checked: {processed} / {len(by_url)}', flush=True)
    ids = [row['id'] for row in results]
    if len(set(ids)) != len(ids): raise ValueError('Duplicate supplier SKUs across canonical products; review before publishing')
    results.sort(key=lambda row: (0, int(row['sku'])) if row['sku'].isdigit() else (1, row['sku']))
    checked = json.loads(OUTPUT.read_text())['checkedDate'] if options.check else datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    snapshot = {'schemaVersion':1, 'supplier':'Motedis', 'source':BASE, 'checkedDate':checked,
                'scope':'All products listed in the official CAD and technical-info database; shop products without a listing are outside this snapshot.',
                'siteDeclaredListingCount':pagination['totalItems'], 'observedListingCount':observed,
                'downloadListingCount':len(listings), 'productLinkedListingCount':sum(1 for row in listings if urllib.parse.urlsplit(row['url']).path.rstrip('/') not in ['', '/en']),
                'unlinkedListingCount':sum(1 for row in listings if urllib.parse.urlsplit(row['url']).path.rstrip('/') in ['', '/en']),
                'indexPageCount':count, 'emptyPageCount':empty_pages, 'linkedProductPageCount':len(by_url),
                'unavailableProducts':unavailable, 'products':results}
    encoded = json.dumps(snapshot, ensure_ascii=False, indent=2) + '\n'
    compact = json.dumps(snapshot, ensure_ascii=False, separators=(',', ':'))
    generated = (
        'package machinekit.catalog;\n\n'
        '/** Generated from the official Motedis technical catalog by tools/motedis/import_catalog.py. */\n'
        'class MotedisCatalogData {\n'
        '  public static function json():String return Embed.text("motedis-catalog.json");\n'
        '}\n'
    )
    if options.check:
        if GENERATED.read_text() != generated: raise ValueError('Embedded catalog wrapper differs from generator')
        if DATA.read_text() != compact: raise ValueError('Embedded catalog data differs from source snapshot')
        if OUTPUT.read_text() != encoded: raise ValueError('Snapshot differs from cached source records')
    else:
        data_temporary = DATA.with_suffix('.tmp'); data_temporary.write_text(compact); data_temporary.replace(DATA)
        generated_temporary = GENERATED.with_suffix('.tmp'); generated_temporary.write_text(generated); generated_temporary.replace(GENERATED)
        temporary = OUTPUT.with_suffix('.tmp'); temporary.write_text(encoded); temporary.replace(OUTPUT)
    print(f'Catalog verified: {len(results)} real products', flush=True)


if __name__ == '__main__': main()
