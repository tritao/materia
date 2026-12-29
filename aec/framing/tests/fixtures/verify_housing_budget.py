"""Check the offline budget and exported snapshot with Chrome or Chromium."""
import html
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

examples = Path(__file__).resolve().parents[2] / "examples"
browser = shutil.which("google-chrome") or shutil.which("chromium")
if not browser:
    raise SystemExit("Install Chrome or Chromium for this browser test")


def run(source, js):
    with tempfile.TemporaryDirectory() as directory:
        page = Path(directory) / "budget.html"
        script = ("<script>document.currentScript.remove();" + js +
                  ";document.body.innerText=JSON.stringify(result)</script></html>")
        page.write_text(source.replace("</html>", script))
        proc = subprocess.run(
            [browser, "--headless", "--disable-gpu", "--user-data-dir="+directory,
             "--dump-dom", page.as_uri()], capture_output=True, text=True, timeout=30, check=True)
        return json.loads(html.unescape(proc.stdout.split("<body>")[-1].split("</body>")[0]))


data = run((examples / "housing-budget.html").read_text(), """
const result={base:update(),csv:csv()}
byId("offer").value="20000";result.offer=update()
byId("reserve").value="0";result.zero=update()
byId("supply").value="14000";result.paired=update();byId("supply").value=""
byId("q0-1").value="";result.blank=update()
byId("n0-1").value="Test & quote";download=(name,data)=>result.saved=data;byId('save').click()
""")
assert data["csv"].replace("\r\n", "\n") == (examples / "housing-costs.csv").read_text()
assert data["base"]["cash"] == [174141.79, 179224.79]
assert data["base"]["gap"] == 4420 and data["base"]["time"] == 4800
assert data["paired"]["frames"] == [17830, 20000] and data["paired"]["gap"] == 2170
assert data["offer"]["cash"][0] == data["base"]["cash"][0]
assert data["zero"]["cash"] == [round(v, 2) for v in data["zero"]["subtotal"]]
assert data["blank"]["cash"] == [None, data["zero"]["cash"][1]]
reopened = run(data["saved"], 'const result=[update(),byId("n0-1").value,main.children.length]')
assert reopened == [data["blank"], "Test & quote", 10]
print("Verified both assembly options, reserve, paired quotes, incomplete rows, CSV and saved copy")
