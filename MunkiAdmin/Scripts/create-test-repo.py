#!/usr/bin/env python3
"""
create-test-repo.py

Create a munki repository filled with dummy content for testing MunkiAdmin.

The content looks like a real repository: products with several versions,
copy_from_dmg, pkg and nopkg items, categories and developers, installs and
receipts arrays, requires/update_for relationships, scripts, blocking
applications, icons, catalogs, and manifests in nested folders with
included manifests and conditional items.

Output is reproducible: the same options and --seed produce the same
repository. Installer items are small placeholder files, so their sizes on
disk don't match installer_item_size.

Examples:
    create-test-repo.py -o /tmp/repo
    create-test-repo.py -o /tmp/big-repo -p 5000 -m 500 --seed 42
    create-test-repo.py -o /tmp/repo --edge-cases --force

Only the Python 3 standard library is needed (Python 3.9 or later).
"""

from __future__ import annotations

import argparse
import datetime
import hashlib
import logging
import os
import plistlib
import random
import shutil
import struct
import subprocess
import sys
import zlib
from pathlib import Path

log = logging.getLogger("create-test-repo")

REPO_DIRS = ("catalogs", "icons", "manifests", "pkgs", "pkgsinfo")
DEFAULT_MAKECATALOGS = "/usr/local/munki/makecatalogs"

# Word lists for product names. Combined as "<Vendor> <Product>".
VENDORS = [
    "Acme", "Globex", "Initech", "Umbrella", "Hooli", "Stark", "Wayne",
    "Wonka", "Cyberdyne", "Soylent", "Tyrell", "Aperture", "Vandelay",
    "Pied Piper", "Massive Dynamic", "Oscorp", "Gringotts", "Monarch",
]
PRODUCTS = [
    "Notes", "Browser", "Mail", "Office", "Studio", "Sync", "VPN", "Agent",
    "Terminal", "Editor", "Viewer", "Backup", "Chat", "Meet", "Draw",
    "Player", "Recorder", "Toolkit", "Monitor", "Converter", "Reader",
    "Launcher", "Password Manager", "Remote Desktop", "Font Pack",
]
CATEGORIES = [
    "Productivity", "Utilities", "Developer Tools", "Security",
    "Communication", "Graphics", "Media", "Drivers", "Fonts",
]
CATALOG_NAMES = [
    "production", "testing", "development", "staging", "beta", "legacy",
    "lab", "pilot", "it-only", "deprecated",
]
GROUP_NAMES = [
    "engineering", "design", "finance", "sales", "support", "students",
    "staff", "labs", "kiosks", "executives",
]
FILLER = (
    "fast reliable secure simple modern lightweight powerful flexible "
    "native universal cloud offline team personal enterprise open "
    "cross-platform managed automatic"
).split()
ARCHITECTURES = (["arm64", "x86_64"], ["arm64"], ["x86_64"])
OS_VERSIONS = ["11.0", "12.0", "13.0", "14.0", "15.0", "26.0"]


# ---------------------------------------------------------------------------
# Helpers


def write_plist(path: Path, value) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as f:
        plistlib.dump(value, f, sort_keys=True)


def solid_png(rgb: tuple[int, int, int], size: int = 64) -> bytes:
    """A minimal solid color PNG, so icons work without third-party modules."""
    def chunk(kind: bytes, data: bytes) -> bytes:
        body = kind + data
        return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)

    row = b"\x00" + bytes(rgb) * size
    header = struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(row * size)) + chunk(b"IEND", b""))


def script(name: str, kind: str) -> str:
    return f"#!/bin/zsh\n# {kind} for {name}\necho \"{kind}: {name}\"\nexit 0\n"


# ---------------------------------------------------------------------------
# Repository generation


class RepoGenerator:
    def __init__(self, args: argparse.Namespace):
        self.args = args
        self.out = Path(args.output)
        self.rng = random.Random(args.seed)
        self.catalogs = self.make_catalog_names(args.catalogs)
        self.products: list[dict] = []   # one per munki name
        self.pkginfos: list[dict] = []   # every pkginfo written
        self.manifest_names: list[str] = []
        self.now = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)

    # -- names -------------------------------------------------------------

    def make_catalog_names(self, count: int) -> list[str]:
        names = CATALOG_NAMES[:count]
        names += [f"catalog-{i}" for i in range(len(names), count)]
        return names

    def unique_product_names(self):
        """Yield (munki name, display name) pairs, never repeating."""
        pairs = [(v, p) for v in VENDORS for p in PRODUCTS]
        self.rng.shuffle(pairs)
        for round_number in range(1_000_000):
            for vendor, product in pairs:
                display = f"{vendor} {product}"
                if round_number:
                    display += f" {round_number + 1}"
                yield display.replace(" ", ""), display, vendor

    # -- pkginfo -----------------------------------------------------------

    def versions(self, count: int) -> list[str]:
        major = self.rng.randint(1, 30)
        minor, patch = self.rng.randint(0, 9), 0
        result = []
        for _ in range(count):
            result.append(f"{major}.{minor}.{patch}")
            step = self.rng.random()
            if step < 0.6:
                patch += self.rng.randint(1, 3)
            elif step < 0.9:
                minor, patch = minor + 1, 0
            else:
                major, minor, patch = major + 1, 0, 0
        return result

    def catalogs_for(self, index: int, count: int) -> list[str]:
        """The newest version is in the first non-production catalog only,
        older versions are also promoted to production."""
        if len(self.catalogs) == 1:
            return list(self.catalogs)
        newest = index == count - 1
        chosen = [self.catalogs[1]] if newest else [self.catalogs[0], self.catalogs[1]]
        extra = [c for c in self.catalogs[2:] if self.rng.random() < 0.15]
        return chosen + extra

    def installer_item(self, name: str, version: str, kind: str) -> tuple[str, str]:
        """Write a placeholder installer item, return (location, sha256)."""
        ext = "dmg" if kind == "copy_from_dmg" else "pkg"
        subdir = self.rng.choice(["apps", "utilities", "plugins", ""])
        location = str(Path(subdir) / f"{name}-{version}.{ext}")
        data = f"placeholder installer item for {name} {version}\n".encode()
        path = self.out / "pkgs" / location
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)
        return location, hashlib.sha256(data).hexdigest()

    def pkginfo(self, product: dict, version: str, index: int, count: int) -> dict:
        name, kind = product["name"], product["kind"]
        bundle_id = f"com.{product['vendor'].lower().replace(' ', '')}.{name.lower()}"
        info: dict = {
            "name": name,
            "version": version,
            "display_name": product["display_name"],
            "description": " ".join(self.rng.sample(FILLER, 6)).capitalize() + ".",
            "category": product["category"],
            "developer": product["vendor"],
            "catalogs": self.catalogs_for(index, count),
            "minimum_os_version": product["min_os"],
            "unattended_install": self.rng.random() < 0.7,
            "_metadata": {
                "created_by": "create-test-repo",
                "creation_date": self.now - datetime.timedelta(days=(count - index) * 30),
                "munki_version": "7.0.0",
            },
        }
        if product.get("supported_architectures"):
            info["supported_architectures"] = product["supported_architectures"]
        if self.rng.random() < 0.1:
            info["maximum_os_version"] = "15.99"
        if self.rng.random() < 0.2:
            info["notes"] = f"Imported from vendor download, build {self.rng.randint(1000, 9999)}."
        if self.rng.random() < 0.1:
            info["RestartAction"] = self.rng.choice(["RequireRestart", "RecommendRestart", "RequireLogout"])

        if kind == "nopkg":
            info["installer_type"] = "nopkg"
            info["installcheck_script"] = script(name, "installcheck_script")
            info["postinstall_script"] = script(name, "postinstall_script")
            info["uninstallable"] = False
        else:
            location, digest = self.installer_item(name, version, kind)
            size_kb = self.rng.randint(500, 4_000_000)
            info.update({
                "installer_item_location": location,
                "installer_item_hash": digest,
                "installer_item_size": size_kb,
                "installed_size": int(size_kb * self.rng.uniform(1.1, 3.0)),
                "uninstallable": True,
            })
            if kind == "copy_from_dmg":
                app = f"{product['display_name']}.app"
                info["installer_type"] = "copy_from_dmg"
                info["items_to_copy"] = [{"source_item": app, "destination_path": "/Applications"}]
                info["uninstall_method"] = "remove_copied_items"
                info["installs"] = [{
                    "type": "application",
                    "path": f"/Applications/{app}",
                    "CFBundleIdentifier": bundle_id,
                    "CFBundleName": product["display_name"],
                    "CFBundleShortVersionString": version,
                    "version_comparison_key": "CFBundleShortVersionString",
                    "minosversion": product["min_os"],
                }]
                info["blocking_applications"] = [app]
            else:
                info["uninstall_method"] = "removepackages"
                info["receipts"] = [{
                    "packageid": f"{bundle_id}.pkg",
                    "version": version,
                    "installed_size": info["installed_size"],
                }]
                if self.rng.random() < 0.3:
                    info["receipts"].append({
                        "packageid": f"{bundle_id}.helper.pkg",
                        "version": version,
                        "optional": True,
                    })
                if self.rng.random() < 0.4:
                    info["postinstall_script"] = script(name, "postinstall_script")
            if self.rng.random() < 0.15:
                info["preinstall_script"] = script(name, "preinstall_script")
            if self.rng.random() < 0.05:
                info["force_install_after_date"] = self.now + datetime.timedelta(days=30)

        for key in ("requires", "update_for"):
            if product.get(key):
                info[key] = product[key]
        if product.get("icon_name"):
            info["icon_name"] = product["icon_name"]
        return info

    def create_products(self) -> None:
        """Split the package count into products with 1-8 versions each."""
        names = self.unique_product_names()
        remaining = self.args.packages
        while remaining > 0:
            name, display, vendor = next(names)
            count = min(remaining, self.rng.choice([1, 1, 2, 3, 3, 4, 5, 8]))
            remaining -= count
            roll = self.rng.random()
            kind = "copy_from_dmg" if roll < 0.6 else ("pkg" if roll < 0.9 else "nopkg")
            self.products.append({
                "name": name, "display_name": display, "vendor": vendor,
                "category": self.rng.choice(CATEGORIES), "kind": kind,
                "versions": self.versions(count),
                "min_os": self.rng.choice(OS_VERSIONS[:4]),
                "supported_architectures": self.rng.choice(ARCHITECTURES) if self.rng.random() < 0.4 else None,
            })

        # Relationships between products that exist
        for product in self.products:
            others = [p["name"] for p in self.products if p is not product]
            if not others:
                break
            roll = self.rng.random()
            if roll < 0.08:
                product["update_for"] = [self.rng.choice(others)]
                product["category"] = "Plugins"
            elif roll < 0.16:
                product["requires"] = [self.rng.choice(others)]

        # Some icons are found by name, some through icon_name, some missing
        for product in self.products:
            roll = self.rng.random()
            if roll < 0.6 and self.args.icons:
                self.write_icon(f"{product['name']}.png")
            elif roll < 0.75 and self.args.icons:
                product["icon_name"] = f"shared/{product['category'].lower().replace(' ', '-')}.png"
                self.write_icon(product["icon_name"])

    def write_icon(self, relative: str) -> None:
        path = self.out / "icons" / relative
        if path.exists():
            return
        path.parent.mkdir(parents=True, exist_ok=True)
        rgb = (self.rng.randint(40, 230), self.rng.randint(40, 230), self.rng.randint(40, 230))
        path.write_bytes(solid_png(rgb))

    def write_pkginfos(self) -> None:
        for product in self.products:
            folder = product["category"].lower().replace(" ", "-")
            versions = product["versions"]
            for index, version in enumerate(versions):
                info = self.pkginfo(product, version, index, len(versions))
                filename = f"{product['name']}-{version}.plist"
                write_plist(self.out / "pkgsinfo" / folder / filename, info)
                self.pkginfos.append(info)

    # -- catalogs ----------------------------------------------------------

    def write_catalogs(self) -> None:
        if self.args.makecatalogs:
            self.run_makecatalogs()
            return
        # Like makecatalogs, leave out items whose catalogs is not an array
        # (the edge cases include one with a string)
        valid = [i for i in self.pkginfos if isinstance(i.get("catalogs"), list)]
        by_catalog: dict[str, list[dict]] = {c: [] for c in self.catalogs}
        for info in valid:
            for catalog in info["catalogs"]:
                by_catalog.setdefault(catalog, []).append(info)
        for catalog, items in by_catalog.items():
            write_plist(self.out / "catalogs" / catalog, items)
        write_plist(self.out / "catalogs" / "all", valid)

    def run_makecatalogs(self) -> None:
        tool = self.args.makecatalogs
        if not os.access(tool, os.X_OK):
            raise SystemExit(f"makecatalogs not found or not executable: {tool}")
        log.info("running %s", tool)
        result = subprocess.run([tool, "--skip-pkg-check", str(self.out)],
                                capture_output=True, text=True)
        if result.returncode != 0:
            log.error("%s", result.stderr.strip())
            raise SystemExit(f"makecatalogs failed with exit code {result.returncode}")

    # -- manifests ---------------------------------------------------------

    def items(self, low: int, high: int) -> list[str]:
        names = [p["name"] for p in self.products]
        return self.rng.sample(names, min(len(names), self.rng.randint(low, high)))

    def manifest(self, catalogs: list[str], includes: list[str], size: tuple[int, int]) -> dict:
        manifest: dict = {"catalogs": catalogs}
        if includes:
            manifest["included_manifests"] = includes
        manifest["managed_installs"] = self.items(*size)
        if self.rng.random() < 0.5:
            manifest["optional_installs"] = self.items(1, size[1])
            if self.rng.random() < 0.5:
                manifest["featured_items"] = manifest["optional_installs"][:2]
        if self.rng.random() < 0.3:
            manifest["managed_uninstalls"] = self.items(1, 3)
        if self.rng.random() < 0.2:
            manifest["managed_updates"] = self.items(1, 3)
        if self.rng.random() < 0.15:
            manifest["default_installs"] = self.items(1, 2)
        if self.rng.random() < 0.3:
            manifest["conditional_items"] = [{
                "condition": self.rng.choice([
                    "machine_type == \"laptop\"",
                    "arch == \"arm64\"",
                    "os_vers_major >= 15",
                ]),
                "managed_installs": self.items(1, 3),
            }]
            if self.rng.random() < 0.5:
                # Nested conditional item
                manifest["conditional_items"][0]["conditional_items"] = [{
                    "condition": "hostname BEGINSWITH \"lab-\"",
                    "optional_installs": self.items(1, 2),
                }]
        if self.rng.random() < 0.2:
            manifest["display_name"] = "Test manifest"
            manifest["notes"] = "Generated by create-test-repo.py"
        return manifest

    def write_manifests(self) -> None:
        """site_default, group manifests that include it, and computer
        manifests (in a nested folder) that include a group."""
        total = self.args.manifests
        if total == 0:
            return
        production = self.catalogs[:1]
        testing = self.catalogs[1:2] + production

        write_plist(self.out / "manifests" / "site_default", self.manifest(production, [], (3, 8)))
        self.manifest_names.append("site_default")
        groups = []
        for i in range(min(total - 1, max(1, total // 10))):
            name = GROUP_NAMES[i] if i < len(GROUP_NAMES) else f"group-{i}"
            group = f"groups/{name}"
            write_plist(self.out / "manifests" / group, self.manifest(production, ["site_default"], (2, 10)))
            groups.append(group)
            self.manifest_names.append(group)
        for i in range(total - 1 - len(groups)):
            serial = "C02" + "".join(self.rng.choices("ABCDEFGHJKLMNPQRSTUVWXYZ0123456789", k=9))
            includes = [self.rng.choice(groups)] if groups else ["site_default"]
            catalogs = testing if self.rng.random() < 0.2 else production
            computer = f"computers/{serial}"
            write_plist(self.out / "manifests" / computer, self.manifest(catalogs, includes, (0, 4)))
            self.manifest_names.append(computer)

    # -- edge cases --------------------------------------------------------

    def write_edge_cases(self) -> list[str]:
        """Files that exercise parsing, validation and name handling."""
        pkgsinfo = self.out / "pkgsinfo" / "edge-cases"
        manifests = self.out / "manifests" / "edge-cases"
        catalog = self.catalogs[1] if len(self.catalogs) > 1 else self.catalogs[0]
        notes = []

        def add(filename: str, info: dict, note: str) -> None:
            info.setdefault("catalogs", [catalog])
            write_plist(pkgsinfo / filename, info)
            self.pkginfos.append(info)
            notes.append(f"pkgsinfo/edge-cases/{filename}: {note}")

        add("Name With Spaces-1.0.plist",
            {"name": "Name With Spaces", "version": "1.0", "installer_type": "nopkg"},
            "name with spaces")
        add("Hyphenated-Name-2.0-beta.1.plist",
            {"name": "Hyphenated-Name", "version": "2.0-beta.1", "installer_type": "nopkg"},
            "hyphens in name and version, referenced as name--version")
        add("Unicode-Ääkköset-1.0.plist",
            {"name": "Ääkköset", "display_name": "Ääkköset ✓", "version": "1.0",
             "installer_type": "nopkg"},
            "non-ASCII name and display name")
        add("Dangling-Update-1.0.plist",
            {"name": "DanglingUpdate", "version": "1.0", "installer_type": "nopkg",
             "update_for": ["DoesNotExist"], "requires": ["AlsoMissing-1.0"]},
            "requires and update_for point at missing packages")
        add("Missing-Installer-1.0.plist",
            {"name": "MissingInstaller", "version": "1.0",
             "installer_item_location": "apps/MissingInstaller-1.0.dmg",
             "installer_item_size": 1234},
            "installer item does not exist in pkgs")
        add("Wrong-Types-1.0.plist",
            {"name": "WrongTypes", "version": "1.0", "installer_type": "nopkg",
             "catalogs": catalog, "blocking_applications": "Not An Array.app",
             "installs": {"type": "file", "path": "/tmp/x"}},
            "string and dictionary values where arrays are expected")
        add("Unknown-Keys-1.0.plist",
            {"name": "UnknownKeys", "version": "1.0", "installer_type": "nopkg",
             "x_custom_key": "kept as is", "x_custom_dict": {"a": [1, 2, 3]}},
            "keys MunkiAdmin does not know")
        add("No-Catalogs-1.0.plist",
            {"name": "NoCatalogs", "version": "1.0", "installer_type": "nopkg", "catalogs": []},
            "empty catalogs array")
        add("Duplicate-1.0-copy.plist",
            {"name": "Name With Spaces", "version": "1.0", "installer_type": "nopkg"},
            "same name and version as another pkginfo")

        (pkgsinfo / "Malformed.plist").write_text("<?xml version=\"1.0\"?>\n<plist><dict><key>name</key>\n")
        notes.append("pkgsinfo/edge-cases/Malformed.plist: not a valid plist")
        write_plist(pkgsinfo / "Top-Level-Array.plist", ["not", "a", "dictionary"])
        notes.append("pkgsinfo/edge-cases/Top-Level-Array.plist: top level is an array")
        (pkgsinfo / ".hidden.plist").write_text("hidden files are skipped\n")
        notes.append("pkgsinfo/edge-cases/.hidden.plist: hidden file, should be ignored")

        write_plist(manifests / "references", {
            "catalogs": [catalog, "nonexistent-catalog"],
            "included_manifests": ["site_default", "edge-cases/missing-manifest"],
            "managed_installs": ["Name With Spaces", "Hyphenated-Name--2.0-beta.1",
                                 "Ääkköset", "NotInAnyCatalog", "WrongTypes-1.0"],
        })
        notes.append("manifests/edge-cases/references: name--version and name-version references, "
                     "missing package, catalog and included manifest")
        write_plist(manifests / "wrong types", {
            "catalogs": catalog, "managed_installs": {"a": "b"},
            "conditional_items": "not an array",
        })
        notes.append("manifests/edge-cases/wrong types: wrong value types, space in the file name")
        (manifests / "malformed").write_text("not a plist at all\n")
        notes.append("manifests/edge-cases/malformed: not a valid plist")
        return notes

    # -- main --------------------------------------------------------------

    def run(self) -> None:
        for directory in REPO_DIRS:
            (self.out / directory).mkdir(parents=True, exist_ok=True)
        self.create_products()
        self.write_pkginfos()
        edge_notes = self.write_edge_cases() if self.args.edge_cases else []
        self.write_manifests()
        self.write_catalogs()

        icons = sum(1 for p in (self.out / "icons").rglob("*.png"))
        log.info("created %s", self.out)
        log.info("  %d pkginfo files for %d names", len(self.pkginfos), len(self.products))
        log.info("  %d catalogs: %s", len(self.catalogs), ", ".join(self.catalogs))
        log.info("  %d manifests", len(self.manifest_names))
        log.info("  %d icons", icons)
        log.info("  seed %d", self.args.seed)
        for note in edge_notes:
            log.info("  edge case %s", note)


# ---------------------------------------------------------------------------
# Command line


def prepare_output(path: Path, force: bool) -> None:
    """Refuse to touch a non-empty directory unless --force is given, and
    even then only delete one that looks like a munki repository."""
    if not path.exists():
        return
    if not path.is_dir():
        raise SystemExit(f"{path} exists and is not a directory")
    if not any(path.iterdir()):
        return
    if not force:
        raise SystemExit(f"{path} is not empty, use --force to replace it")
    if not (path / "pkgsinfo").is_dir():
        raise SystemExit(f"{path} does not look like a munki repository (no pkgsinfo), not deleting it")
    log.info("removing existing repository at %s", path)
    shutil.rmtree(path)


def positive(value: str) -> int:
    number = int(value)
    if number < 0:
        raise argparse.ArgumentTypeError("must be zero or more")
    return number


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Create a munki repository with dummy content for testing MunkiAdmin.",
        formatter_class=argparse.ArgumentDefaultsHelpFormatter)
    parser.add_argument("-o", "--output", required=True, help="directory for the repository")
    parser.add_argument("-p", "--packages", type=positive, default=100, help="number of pkginfo files")
    parser.add_argument("-c", "--catalogs", type=positive, default=3, help="number of catalogs (at least 1)")
    parser.add_argument("-m", "--manifests", type=positive, default=20, help="number of manifests")
    parser.add_argument("--seed", type=int, default=1, help="random seed, the same seed gives the same repository")
    parser.add_argument("--no-icons", dest="icons", action="store_false", help="don't create icons")
    parser.add_argument("--edge-cases", action="store_true",
                        help="also add malformed and unusual files to test scanning and validation")
    parser.add_argument("--makecatalogs", nargs="?", const=DEFAULT_MAKECATALOGS, metavar="PATH",
                        help="build catalogs with munki's makecatalogs instead of writing them directly")
    parser.add_argument("-f", "--force", action="store_true", help="replace an existing repository")
    parser.add_argument("-v", "--verbose", action="store_true", help="debug logging")
    args = parser.parse_args(argv)
    if args.catalogs < 1:
        parser.error("--catalogs must be at least 1")
    return args


def main(argv: list[str] | None = None) -> int:
    args = parse_args(sys.argv[1:] if argv is None else argv)
    logging.basicConfig(level=logging.DEBUG if args.verbose else logging.INFO, format="%(message)s")
    output = Path(args.output).expanduser()
    args.output = str(output)
    prepare_output(output, args.force)
    try:
        RepoGenerator(args).run()
    except OSError as error:
        log.error("failed: %s", error)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
