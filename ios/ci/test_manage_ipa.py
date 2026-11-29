import contextlib
import hashlib
import io
from pathlib import Path
import plistlib
import tempfile
import unittest
import zipfile
from manage_ipa import install, plan, prune


def ipa(folder, version, build, sha):
    path = folder / f"Kadr-{version}-{sha}-unsigned.ipa"
    info = {"CFBundleShortVersionString": version, "CFBundleVersion": str(build), "CFBundleSupportedPlatforms": ["iPhoneOS"], "CFBundleIdentifier": "app.kadr.prototype"}
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("Payload/Kadr.app/Info.plist", plistlib.dumps(info))
        archive.writestr("Payload/Kadr.app/Kadr", b"\xcf\xfa\xed\xfe" + (0x0100000C).to_bytes(4, "little") + bytes(32))
    return path


class RetentionTests(unittest.TestCase):
    def test_first_and_three_versions_not_lexicographic(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            first = ipa(root, "0.2.0", 1, "aaaaaaa")
            ipa(root, "0.4.9", 2, "bbbbbbb")
            ipa(root, "0.4.10", 3, "ccccccc")
            ipa(root, "0.7.0", 4, "ddddddd")
            ipa(root, "0.7.1", 5, "eeeeeee")
            latest = ipa(root, "0.7.1", 6, "fffffff")
            keep, remove, newest = plan(root)
            self.assertEqual({p.name for p in keep}, {first.name, "Kadr-0.4.10-ccccccc-unsigned.ipa", "Kadr-0.7.0-ddddddd-unsigned.ipa", latest.name})
            self.assertEqual(newest, latest)
            self.assertEqual(len(remove), 2)

    def test_dry_run_does_not_delete_and_apply_preserves_unknown(self):
        with tempfile.TemporaryDirectory() as temporary, contextlib.redirect_stdout(io.StringIO()):
            root = Path(temporary).resolve()
            for i in range(5): ipa(root, f"0.1.{i}", i, f"{i:07x}")
            unknown = root / "my-notes.zip"; unknown.write_bytes(b"notes")
            download = root / "Kadr-iOS-0.1.4.zip"; download.write_bytes(b"cache")
            prune(root, clean_downloads=True)
            self.assertEqual(len(list(root.glob("*.ipa"))), 5)
            prune(root, apply=True, clean_downloads=True)
            self.assertTrue(unknown.exists()); self.assertFalse(download.exists())
            self.assertEqual(len(list(root.glob("*.ipa"))), 5)  # four builds plus current alias
            alias_hash = hashlib.sha256((root / "Kadr-unsigned.ipa").read_bytes()).hexdigest()
            prune(root, apply=True)
            self.assertEqual(alias_hash, hashlib.sha256((root / "Kadr-unsigned.ipa").read_bytes()).hexdigest())

    def test_corruption_aborts_before_deletion(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary).resolve()
            for i in range(5): ipa(root, f"0.1.{i}", i, f"{i:07x}")
            bad = root / "Kadr-0.2.0-fffffff-unsigned.ipa"; bad.write_bytes(b"broken")
            with self.assertRaises(zipfile.BadZipFile): prune(root, apply=True)
            self.assertEqual(len(list(root.glob("*.ipa"))), 6)

    def test_install_checks_digest_and_extracts_only_exact_filename(self):
        with tempfile.TemporaryDirectory() as temporary, contextlib.redirect_stdout(io.StringIO()):
            base = Path(temporary).resolve(); source = ipa(base, "0.7.3", 105, "1234567")
            artifact = base / "artifact.zip"
            with zipfile.ZipFile(artifact, "w") as archive: archive.write(source, "Kadr-unsigned.ipa")
            target = base / "output"
            with self.assertRaises(ValueError): install(artifact, target, "abcdef0", "0" * 64)
            self.assertFalse((target / "Kadr-unsigned.ipa").exists())
            install(artifact, target, "abcdef0", hashlib.sha256(artifact.read_bytes()).hexdigest())
            self.assertEqual((target / "Kadr-unsigned.ipa").read_bytes(), source.read_bytes())
            with zipfile.ZipFile(artifact, "w") as archive: archive.write(source, "../Kadr-unsigned.ipa")
            with self.assertRaises(ValueError): install(artifact, target, "abcdef0")


if __name__ == "__main__": unittest.main()
