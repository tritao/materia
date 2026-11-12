"""Measurement-only exact window extraction; never infer site object counts from byte weights."""
import collections
import json
import pathlib
import sys


def analyze(path):
    data = json.loads(pathlib.Path(path).read_text())
    assert data['every'] == 1, 'site census must sample every byte'
    assert data['allocations'] == sum(row['count'] for row in data['types'])
    marker = lambda row: 'ActionCensusCalibrationMarker' in row['type']
    marker_types = [row for row in data['types'] if marker(row)]
    marker_stacks = [row for row in data['stacks'] if marker(row)]
    assert sum(row['count'] for row in marker_types) == 1, marker_types
    marker_bytes = sum(row['bytes'] for row in marker_types)
    # The VM's initial zero sampling budget adds exactly one weighted byte.
    assert sum(row['bytes'] for row in marker_stacks) == marker_bytes + 1
    types = [row for row in data['types'] if not marker(row)]
    stacks = [row for row in data['stacks'] if not marker(row)]
    total_bytes = sum(row['bytes'] for row in types)
    assert sum(row['bytes'] for row in stacks) == total_bytes
    by_type = collections.defaultdict(lambda: {'objects': 0, 'bytes': 0})
    for row in types:
        # The census keys hl_type pointers; duplicate printed names are summed.
        by_type[row['type']]['objects'] += row['count']
        by_type[row['type']]['bytes'] += row['bytes']
    sites = collections.defaultdict(int)
    for row in stacks:
        function = row['frames'][0] if row['frames'] else '<unavailable allocation frame>'
        sites[(function, row['type'])] += row['bytes']
    result_sites = [dict(function=fn, type=ty, bytes=size)
                    for (fn, ty), size in sorted(sites.items(), key=lambda item: (-item[1], item[0]))]
    return dict(objects=sum(row['objects'] for row in by_type.values()), bytes=total_bytes,
                calibration=dict(objects=1, bytes=marker_bytes, stackBytes=marker_bytes + 1),
                types=dict(sorted(by_type.items())), sites=result_sites, stacks=stacks)


if __name__ == '__main__':
    print(json.dumps(analyze(sys.argv[1]), indent=2))
