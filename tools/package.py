"""Make the unsigned build yours: write in your stops and bundle ids, sign it, install it on the iPhone (the watch app follows).

  python tools/package.py                      newest GitHub build -> configure -> sign -> install
  python tools/package.py --ipa X.ipa          use an unsigned IPA you already have
  python tools/package.py --no-install         stop after signing (build/OneTapTransit-signed.ipa)
  python tools/package.py --no-complication    leave the watch-face complication out (if the watch refuses it)
  python tools/package.py --replace            install even if another app already uses your app id

Everything personal comes from local/config.json (kept out of git; format in config.example.json): the stops,
the repo, and where your signing certificate, provisioning profile and zsign are. The bundle ids come from the
profile: the build's placeholder prefix com.example.onetaptransit becomes the profile's app id
(watch app <id>.watchkitapp, complication <id>.watchkitapp.complication). Changing stops needs no new build.
Needs: zsign (github.com/zhlynn/zsign), pymobiledevice3, and gh (only to download the build).
On Windows the complication needs a Linux zsign in WSL ("zsign": "wsl:<distro>:<path>"; see zsign_command).
"""
import argparse
import hashlib
import json
import plistlib
import re
import shutil
import struct
import subprocess
import sys
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent.parent
CONFIG = HERE / "local" / "config.json"
BUILD = HERE / "build"
ARTIFACT = "OneTapTransit-unsigned"
BUILD_ID = "com.example.onetaptransit"
BUNDLE_PLIST = re.compile(r"(Payload/.+\.(?:app|appex))/Info\.plist")
ID_KEYS = ("CFBundleIdentifier", "WKCompanionAppBundleIdentifier")


def die(message):
    sys.exit(f"[RED] {message}")


def say(message):
    print(f"== {message}", flush=True)


def load_config():
    if not CONFIG.exists():
        die(f"missing {CONFIG} (copy config.example.json there and fill it in)")
    cfg = json.loads(CONFIG.read_text(encoding="utf-8"))
    stops = cfg.get("stops") or []
    if not stops or not all(s.get("id") and s.get("name") for s in stops):
        die("config.json needs a 'stops' list of {name, id, walk}")
    signing = cfg.get("signing") or {}
    for key in ("zsign", "p12", "provision", "passwordFile", "passwordKey"):
        if not signing.get(key):
            die(f"config.json: signing.{key} is missing")
    for key in ("zsign", "p12", "provision", "passwordFile"):
        if key == "zsign" and signing[key].startswith("wsl:"):
            continue
        if not Path(signing[key]).exists():
            die(f"signing.{key} not found: {signing[key]}")
    return cfg


def profile_entitlements(cfg):
    data = Path(cfg["signing"]["provision"]).read_bytes()
    profile = plistlib.loads(data[data.index(b"<?xml"):data.index(b"</plist>") + 8])
    granted = profile["Entitlements"]
    ent = {k: granted[k] for k in ("application-identifier", "com.apple.developer.team-identifier") if k in granted}
    app_id = ent.get("application-identifier", "").partition(".")[2]
    if not app_id or "*" in app_id:
        die("the provisioning profile needs one explicit app id (not a wildcard)")
    return ent, app_id


def password(cfg):
    signing = cfg["signing"]
    for line in Path(signing["passwordFile"]).read_text(encoding="utf-8").splitlines():
        key, sep, value = line.partition(":")
        if sep and key.strip() == signing["passwordKey"]:
            return value.strip()
    die("no matching line in the password file (expected '<passwordKey>: <password>')")


def info_keys(cfg):
    return {
        "OTTDestinations": [{"name": s["name"], "id": s["id"], "walk": int(s.get("walk", 0))} for s in cfg["stops"]],
        "OTTFinalLabel": cfg.get("finalLabel", ""),
        "OTTMaxWaitMinutes": int(cfg.get("maxWaitMinutes", 60)),
        "OTTMaxFinalWalkMinutes": int(cfg.get("maxFinalWalkMinutes", 8)),
        "OTTFallbackMinutes": int(cfg.get("fallbackMinutes", 10)),
    }


def download(repo):
    say(f"download the newest successful build from {repo}")
    r = subprocess.run(["gh", "run", "list", "--repo", repo, "--workflow", "build.yml", "--status", "success",
                        "--limit", "1", "--json", "databaseId,headSha,createdAt"], capture_output=True, text=True)
    if r.returncode:
        die(f"gh run list failed: {r.stderr.strip()}")
    runs = json.loads(r.stdout or "[]")
    if not runs:
        die("no successful build on GitHub yet")
    run = runs[0]
    print(f"   run {run['databaseId']} ({run['createdAt']}, {run['headSha'][:10]})")
    dest = BUILD / "artifact"
    shutil.rmtree(dest, ignore_errors=True)
    r = subprocess.run(["gh", "run", "download", str(run["databaseId"]), "--repo", repo, "--name", ARTIFACT,
                        "--dir", str(dest)])
    if r.returncode:
        die("gh run download failed")
    ipa = dest / "OneTapTransit-unsigned.ipa"
    if not ipa.exists():
        die(f"the artifact has no {ipa.name}")
    return ipa


def configure(src, cfg, app_id, keep_complication):
    """Write the stops and the real bundle ids into every bundle's Info.plist (app, watch app, complication)."""
    say("write in the stops and bundle ids")
    out = BUILD / "OneTapTransit-configured.ipa"
    keys = info_keys(cfg)
    bundles = []
    bundle_dirs = []
    with zipfile.ZipFile(src) as zin, zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zout:
        for info in zin.infolist():
            name = info.filename
            if not keep_complication and ".appex/" in name:
                continue
            data = zin.read(info)
            m = BUNDLE_PLIST.fullmatch(name)
            if m:
                fmt = plistlib.FMT_BINARY if data.startswith(b"bplist") else plistlib.FMT_XML
                plist = plistlib.loads(data)
                for key in ID_KEYS:
                    value = plist.get(key)
                    if isinstance(value, str) and (value == BUILD_ID or value.startswith(BUILD_ID + ".")):
                        plist[key] = app_id + value[len(BUILD_ID):]
                if not str(plist.get("CFBundleIdentifier", "")).startswith(app_id):
                    die(f"{m.group(1)} has an unexpected bundle id: {plist.get('CFBundleIdentifier')}")
                plist.update(keys)
                data = plistlib.dumps(plist, fmt=fmt)
                bundles.append(f"{m.group(1).split('/')[-1]}: {plist['CFBundleIdentifier']}")
                bundle_dirs.append(m.group(1))
            zout.writestr(info, data)
        # zsign embeds the profile only in the main app; the watch refuses a watch app (and its extensions)
        # without their own embedded.mobileprovision, so every bundle gets a copy before signing.
        profile = Path(cfg["signing"]["provision"]).read_bytes()
        names = set(zin.namelist())
        for bundle in bundle_dirs:
            target = f"{bundle}/embedded.mobileprovision"
            if target not in names:
                zout.writestr(target, profile)
                print(f"   + profile in {bundle.split('/')[-1]}")
    for b in bundles:
        print(f"   {b}")
    want = 3 if keep_complication else 2
    if len(bundles) != want:
        die(f"expected {want} bundles in the IPA, found {len(bundles)}")
    print("   stops: " + " -> ".join(s["name"] for s in cfg["stops"]))
    return out


def zsign_command(setting):
    """The zsign command and a converter for the paths it gets.

    'wsl:<distro>:<path>' runs a Linux build of zsign inside WSL. Use it on Windows when the app has the
    complication: the Windows build orders nested bundles by counting '/' in their paths, which Windows writes
    with '\\', so it seals the watch app before it signs the complication inside it, and the watch refuses the app
    ("A signed resource has been added, modified, or deleted", 0xe8008017). The Linux build gets the order right.
    """
    if setting.startswith("wsl:"):
        _, distro, path = setting.split(":", 2)

        def to_wsl(p):
            p = Path(p).resolve()
            return f"/mnt/{p.drive[0].lower()}{p.as_posix()[2:]}"
        return ["wsl.exe", "-d", distro, "--", path], to_wsl
    return [setting], str


def sign(src, cfg, entitlements):
    """Sign every bundle with zsign, then check every seal the way the phone and the watch will."""
    signing = cfg["signing"]
    say("sign (zsign" + (" in WSL)" if signing["zsign"].startswith("wsl:") else ")"))
    signed = BUILD / "OneTapTransit-signed.ipa"
    work = BUILD / "signing"
    ent_file = BUILD / "entitlements.plist"
    ent_file.write_bytes(plistlib.dumps(entitlements))
    zsign, path = zsign_command(signing["zsign"])
    shutil.rmtree(work, ignore_errors=True)
    with zipfile.ZipFile(src) as z:
        z.extractall(work)
    app = next((work / "Payload").glob("*.app"))
    r = subprocess.run([*zsign, "-q", "-f", "-k", path(signing["p12"]), "-p", password(cfg),
                        "-m", path(signing["provision"]), "-e", path(ent_file), path(app)],
                       capture_output=True, text=True, errors="replace", cwd=BUILD)   # zsign writes .zsign_cache/ here
    if r.returncode:
        die("zsign failed:\n" + (r.stdout + r.stderr)[-800:])
    problems = seal_problems(app)
    if problems:
        hint = ""
        if any(".appex" in p for p in problems) and not signing["zsign"].startswith("wsl:"):
            hint = "\n   (the Windows zsign can't sign the complication: use a Linux zsign in WSL, or --no-complication)"
        die("the signature check fails:\n   " + "\n   ".join(problems) + hint)
    print("   every seal checks out")
    if signed.exists():
        signed.unlink()
    with zipfile.ZipFile(signed, "w", zipfile.ZIP_DEFLATED) as z:
        for f in sorted(work.rglob("*")):
            z.write(f, f.relative_to(work).as_posix())
    fix_modes(signed)
    shutil.rmtree(work, ignore_errors=True)
    return signed


def code_directories(exe):
    """(special slot hashes, cdhash) of the main CodeDirectory in every slice of a Mach-O file."""
    data = exe.read_bytes()
    slices = []
    if data[:4] == b"\xca\xfe\xba\xbe":
        for i in range(struct.unpack(">I", data[4:8])[0]):
            _, _, off, size, _ = struct.unpack(">IIIII", data[8 + 20 * i:28 + 20 * i])
            slices.append(data[off:off + size])
    else:
        slices.append(data)
    result = []
    for s in slices:
        pos = 32 if struct.unpack("<I", s[:4])[0] == 0xFEEDFACF else 28
        sig = None
        for _ in range(struct.unpack("<I", s[16:20])[0]):
            cmd, size = struct.unpack("<II", s[pos:pos + 8])
            if cmd == 0x1D:   # LC_CODE_SIGNATURE
                sig = struct.unpack("<II", s[pos + 8:pos + 16])
            pos += size
        if not sig:
            return []
        blob = s[sig[0]:sig[0] + sig[1]]
        for i in range(struct.unpack(">I", blob[8:12])[0]):
            kind, off = struct.unpack(">II", blob[12 + 8 * i:20 + 8 * i])
            if kind == 0 and struct.unpack(">I", blob[off:off + 4])[0] == 0xFADE0C02:
                cd = blob[off:off + struct.unpack(">I", blob[off + 4:off + 8])[0]]
                hash_off, special_count, hash_size = struct.unpack(">I", cd[16:20])[0], struct.unpack(">I", cd[24:28])[0], cd[36]
                special = {k: cd[hash_off - k * hash_size:hash_off - (k - 1) * hash_size] for k in range(1, special_count + 1)}
                result.append((special, hashlib.sha256(cd).digest()[:20]))
    return result


def seal_problems(bundle, prefix=""):
    """What installd would refuse: wrong Info.plist/CodeResources slots, wrong or unsealed files, in every bundle."""
    problems = []
    name = prefix + bundle.name
    exe = bundle / plistlib.loads((bundle / "Info.plist").read_bytes())["CFBundleExecutable"]
    resources = bundle / "_CodeSignature" / "CodeResources"
    if not resources.exists():
        return [f"{name}: not signed"]
    info_hash = hashlib.sha256((bundle / "Info.plist").read_bytes()).digest()
    res_hash = hashlib.sha256(resources.read_bytes()).digest()
    directories = code_directories(exe)
    if not directories:
        problems.append(f"{name}: executable not signed")
    for special, _ in directories:
        if special.get(1) != info_hash or special.get(3) != res_hash:
            problems.append(f"{name}: signature doesn't match its Info.plist/CodeResources")
    files = plistlib.loads(resources.read_bytes()).get("files2", {})
    for key, value in files.items():
        f = bundle / key
        if isinstance(value, dict) and "cdhash" in value:
            if value["cdhash"] not in [h for _, h in code_directories(f / plistlib.loads((f / "Info.plist").read_bytes())["CFBundleExecutable"])]:
                problems.append(f"{name}: nested {key} changed after sealing")
        elif isinstance(value, dict) and "hash2" in value:
            if not f.is_file() or hashlib.sha256(f.read_bytes()).digest() != value["hash2"]:
                problems.append(f"{name}: {key} changed after sealing")
    for f in bundle.rglob("*"):
        rel = f.relative_to(bundle).as_posix()
        if not f.is_file() or rel.startswith("_CodeSignature/") or rel in ("Info.plist", "PkgInfo") or f == exe:
            continue
        if not any(rel == k or rel.startswith(k + "/") for k in files):
            problems.append(f"{name}: {rel} is not sealed")
    for folder in ("Watch", "PlugIns"):
        if (bundle / folder).is_dir():
            for nested in sorted((bundle / folder).iterdir()):
                if nested.suffix in (".app", ".appex"):
                    problems += seal_problems(nested, f"{name}/")
    return problems


def fix_modes(ipa):
    """zsign on Windows writes no Unix file modes; iOS needs +x on every bundle's executable (else 0xe8008017)."""
    tmp = ipa.with_suffix(".tmp")
    with zipfile.ZipFile(ipa) as zin:
        executables = set()
        for name in zin.namelist():
            m = BUNDLE_PLIST.fullmatch(name)
            if m:
                exe = plistlib.loads(zin.read(name)).get("CFBundleExecutable")
                if exe:
                    executables.add(f"{m.group(1)}/{exe}")
        with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as zout:
            for info in zin.infolist():
                is_dir = info.filename.endswith("/")
                entry = zipfile.ZipInfo(info.filename, date_time=info.date_time)
                entry.create_system = 3
                entry.compress_type = zipfile.ZIP_STORED if is_dir else zipfile.ZIP_DEFLATED
                mode = 0o40755 if is_dir else 0o100755 if info.filename in executables else 0o100644
                entry.external_attr = (mode << 16) | (0x10 if is_dir else 0)
                zout.writestr(entry, b"" if is_dir else zin.read(info))
    tmp.replace(ipa)
    with zipfile.ZipFile(ipa) as z:
        if z.testzip():
            die("the signed IPA fails its CRC check")
        names = set(z.namelist())
    missing = [e for e in executables if e not in names]
    if missing:
        die(f"executables missing from the IPA: {missing}")
    for e in sorted(executables):
        print(f"   +x {e.split('/')[-1]}")


def installed_app(app_id, udid_args):
    r = subprocess.run([sys.executable, "-m", "pymobiledevice3", "apps", "list", *udid_args],
                       capture_output=True, text=True, encoding="utf-8", errors="replace")
    if r.returncode:
        die("can't read the iPhone's apps (connected by USB, unlocked, trusted?)\n" + r.stderr[-600:])
    try:
        apps = json.loads(r.stdout)
    except json.JSONDecodeError:
        return None
    if isinstance(apps, dict):
        return apps.get(app_id)
    if isinstance(apps, list):
        return next((a for a in apps if isinstance(a, dict) and a.get("CFBundleIdentifier") == app_id), None)
    return None


def install(signed, app_id, app_name, udid_args, replace):
    say("install on the iPhone")
    current = installed_app(app_id, udid_args)
    if current:
        name = current.get("CFBundleDisplayName") or current.get("CFBundleName") or "?"
        if name != app_name and not replace:
            die(f"'{name}' already uses this app id on the iPhone; installing replaces it. Re-run with --replace to do that.")
        print(f"   replaces the installed '{name}'")
    r = subprocess.run([sys.executable, "-m", "pymobiledevice3", "apps", "install", *udid_args, str(signed)])
    if r.returncode:
        die("install failed (see above)")
    print("\nInstalled. On the iPhone: Watch app > My Watch > Transit > Install (if it doesn't install by itself).\n"
          "First time only, on the watch: Settings > Privacy & Security > Developer Mode on, restart.\n"
          "Then add the complication: touch and hold the watch face > Edit > Complications > Transit.")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ipa", type=Path, help="unsigned IPA (default: download the newest GitHub build)")
    ap.add_argument("--repo", help="GitHub repo with the build workflow (default: 'repo' in config.json)")
    ap.add_argument("--no-install", action="store_true")
    ap.add_argument("--no-complication", action="store_true")
    ap.add_argument("--replace", action="store_true")
    ap.add_argument("--udid", help="iPhone UDID, if more than one device is connected")
    args = ap.parse_args()

    cfg = load_config()
    entitlements, app_id = profile_entitlements(cfg)
    BUILD.mkdir(exist_ok=True)
    src = args.ipa
    if src is None:
        repo = args.repo or cfg.get("repo")
        if not repo:
            die("no IPA given and no 'repo' in config.json")
        src = download(repo)
    configured = configure(src, cfg, app_id, keep_complication=not args.no_complication)
    signed = sign(configured, cfg, entitlements)
    print(f"   signed: {signed} ({signed.stat().st_size / 2**20:.1f} MB)")
    if not args.no_install:
        install(signed, app_id, cfg.get("appName", "Transit"), ["--udid", args.udid] if args.udid else [], args.replace)


if __name__ == "__main__":
    main()
