import json, pathlib
c=json.loads((pathlib.Path(__file__).resolve().parents[1]/"distros/catalog.json").read_text())
assert c["schema"]==1 and c["architecture"]=="aarch64"
assert [d["id"] for d in c["distros"]]==["debian","alpine","archlinux","fedora","kali","void","ubuntu"]
assert all(d["official"].startswith("https://") for d in c["distros"])
assert len({d["id"] for d in c["distros"]})==7
print("PASS official distro catalog")
