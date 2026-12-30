import json
import subprocess
import sys
import tempfile
from pathlib import Path
import unittest

SCRIPT = Path(__file__).resolve().parent / "check_string_catalog.py"
TARGETS = ("HermesMobile", "HermesLiveActivityWidget", "HermesNotificationService")


def translated(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


class CheckStringCatalogTests(unittest.TestCase):
    """Runs the script the way CI does, against a fake DerivedData and catalog."""

    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        self.source = self.root / "View.swift"
        self.source.write_text("// source\n")

    def tearDown(self):
        self.directory.cleanup()

    def stringsdata(self, target, keys, source=None, arch="arm64", table="Localizable"):
        folder = (self.root / "dd" / "Build" / "Intermediates.noindex" / "HermesMobile.build"
                  / "Debug-iphonesimulator" / f"{target}.build" / "Objects-normal" / arch)
        folder.mkdir(parents=True, exist_ok=True)
        entries = [{"key": key, "location": {"startingLine": line}} for key, line in keys]
        path = folder / f"{(source or self.source).stem}.stringsdata"
        # One file per source holds every table that source uses, like the compiler's output.
        data = json.loads(path.read_text()) if path.exists() else {"source": str(source or self.source), "tables": {}}
        data["tables"].setdefault(table, []).extend(entries)
        path.write_text(json.dumps(data))

    def every_target(self, keys):
        for target in TARGETS:
            self.stringsdata(target, keys)

    def omh_catalog(self, translations, language="en"):
        strings = {key: {"localizations": {"ko": value}} for key, value in translations.items()}
        catalog = self.root / "OMH.xcstrings"
        catalog.write_text(json.dumps({"sourceLanguage": language, "strings": strings}))

    def run_check(self, catalog_keys):
        catalog = self.root / "Localizable.xcstrings"
        catalog.write_text('{"strings": {%s}}' % ", ".join(f"{json.dumps(key)}: {{}}" for key in catalog_keys))
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--derived-data", str(self.root / "dd"), "--catalog", str(catalog)],
            capture_output=True, text=True, env={"PATH": "/usr/bin:/bin"},
        )

    def test_passes_when_catalog_and_code_have_the_same_keys(self):
        self.every_target([("Send", 3)])
        self.stringsdata("HermesMobile", [("Send", 3)], arch="x86_64")
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("matches all 1 extracted keys", result.stdout)

    def test_unused_and_doubled_keys_fail(self):
        self.every_target([("Send", 3)])
        for catalog_keys, named in ((["Send", "Old key"], '"Old key"'), (["Send", "Send"], '"Send"')):
            result = self.run_check(catalog_keys)
            self.assertEqual(result.returncode, 1)
            self.assertIn(named, result.stdout)

    def test_missing_key_fails_and_names_source_line_and_targets(self):
        self.every_target([("Send", 3), ("Retry %@", 9)])
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 1)
        self.assertIn('"Retry %@"', result.stdout)
        self.assertIn("View.swift:9", result.stdout)
        self.assertIn("HermesLiveActivityWidget, HermesMobile, HermesNotificationService", result.stdout)

    def test_ignores_other_tables_and_sources_deleted_since_the_build(self):
        self.every_target([("Send", 3)])
        self.stringsdata("HermesMobile", [("Shortcut phrase", 1)], table="AppShortcuts")
        self.stringsdata("HermesMobile", [("Gone", 2)], source=self.root / "Deleted.swift")
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        # The mixed-table file still contributes its Localizable key.
        self.assertEqual(self.run_check([]).returncode, 1)

    def test_missing_target_output_is_an_error_not_a_pass(self):
        self.stringsdata("HermesMobile", [("Send", 3)])
        result = self.run_check(["Send"])
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no .stringsdata files for HermesLiveActivityWidget", result.stderr)

    def test_omh_sources_and_explicit_table_use_only_omh_catalog(self):
        self.every_target([("Send", 3)])
        translations = {"Open": translated("열기")}
        self.stringsdata("HermesMobile", [("Open", 2)], table="OMH")
        for path, key in (("Features/OMH/Sub/Panel.swift", "Panel"),
                          ("Models/OMHJob.swift", "Job"),
                          ("Networking/Hermes/HermesOMHClient.swift", "Client")):
            source = self.root / "HermesMobile" / path
            source.parent.mkdir(parents=True, exist_ok=True)
            source.touch()
            self.stringsdata("HermesMobile", [(key, 1)], source=source)
            translations[key] = translated("보기")
        self.omh_catalog(translations)
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_wrapper_in_shared_source_preserves_other_localizable_keys(self):
        self.source.write_text('Button("Send") { show(String(omh: "Open")) }\n'
                               'String(omh:\n    "Retry \\(name)")\n')
        self.every_target([("Open", 1), ("Send", 1), ("Retry %@", 3)])
        self.omh_catalog({"Open": translated("열기"), "Retry %@": translated("%@ 재시도")})
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_leading_interpolation_matches_only_the_full_omh_key(self):
        self.source.write_text('Button("Send") { show(String(omh: "\\(max(n, 1)) steps")) }\n')
        self.every_target([("Send", 1), ("%lld steps", 1)])
        self.omh_catalog({"%lld steps": translated("%lld단계")})
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_missing_omh_key_fails_even_when_localizable_has_it(self):
        self.every_target([("Send", 3)])
        self.stringsdata("HermesMobile", [("Send", 4)], table="OMH")
        self.omh_catalog({})
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 1)
        self.assertIn("missing from HermesMobile/Resources/OMH.xcstrings", result.stdout)
        self.assertIn("View.swift:4", result.stdout)

    def test_unused_omh_key_fails_even_when_localizable_uses_it(self):
        self.every_target([("Send", 3)])
        self.omh_catalog({"Send": translated("보내기")})
        result = self.run_check(["Send"])
        self.assertEqual(result.returncode, 1)
        self.assertIn("OMH.xcstrings lists 1 key(s) that no target uses", result.stdout)

    def test_missing_omh_catalog_fails_for_omh_use(self):
        self.every_target([])
        self.stringsdata("HermesMobile", [("Open", 2)], table="OMH")
        result = self.run_check([])
        self.assertEqual(result.returncode, 1)
        self.assertIn("Missing OMH.xcstrings", result.stdout)
        self.assertNotIn("missing from HermesMobile/Resources/Localizable", result.stdout)

    def test_omh_requires_english_source(self):
        self.every_target([])
        self.omh_catalog({}, language="fr")
        result = self.run_check([])
        self.assertEqual(result.returncode, 1)
        self.assertIn("English", result.stdout)

    def test_omh_requires_translated_nonempty_korean(self):
        self.every_target([])
        self.stringsdata("HermesMobile", [("Open", 1)], table="OMH")
        for korean in ({}, translated("  "), translated("열기", "needs_review")):
            with self.subTest(korean=korean):
                self.omh_catalog({"Open": korean})
                result = self.run_check([])
                self.assertEqual(result.returncode, 1)
                self.assertIn("translated Korean", result.stdout)

    def test_omh_checks_each_plural_and_requires_other(self):
        self.every_target([])
        self.stringsdata("HermesMobile", [("%lld jobs", 1)], table="OMH")
        good = translated("%lld개")
        for plural, expected in (({"other": good}, 0), ({"one": good}, 1),
                                 ({"one": translated(""), "other": good}, 1),
                                 ({"one": translated("%@개"), "other": good}, 1)):
            with self.subTest(plural=plural):
                self.omh_catalog({"%lld jobs": {"variations": {"plural": plural}}})
                result = self.run_check([])
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)

    def test_omh_format_arguments_allow_positional_reordering_only(self):
        self.every_target([])
        key = "%@ at %lld%%"
        self.stringsdata("HermesMobile", [(key, 1)], table="OMH")
        for value, expected in (("%2$lld%% %1$@", 0), ("%lld%% %@", 1), ("%@", 1), ("%@ %lld %@", 1)):
            with self.subTest(value=value):
                self.omh_catalog({key: translated(value)})
                result = self.run_check([])
                self.assertEqual(result.returncode, expected, result.stdout + result.stderr)


if __name__ == "__main__":
    unittest.main()
