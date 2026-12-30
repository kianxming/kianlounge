"""End-to-end tests run only against disposable app trees."""

from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest


class RebrandTests(unittest.TestCase):
    def setUp(self):
        temp = TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "ci").mkdir()
        shutil.copyfile(Path(__file__).with_name("rebrand.py"), self.root / "ci/rebrand.py")

    def put(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_bytes(text.encode())
        return file

    def run_script(self, *args, status=0):
        run = subprocess.run([sys.executable, "ci/rebrand.py", *args], cwd=self.root,
                             capture_output=True, text=True)
        self.assertEqual(run.returncode, status, run.stderr)
        return run

    def snapshot(self):
        return {p: p.read_bytes() for p in self.root.rglob("*") if p.is_file()}

    def test_check_write_and_repeat(self):
        targets = ["HermesMobile", "HermesLiveActivityWidget", "HermesNotificationService",
                   "HermesShareExtension", "HermesMobileTests"]
        files = []
        for index, target in enumerate(targets):
            line = 'XCTAssertEqual(title, "Ask Hermex")' if target.endswith("Tests") else 'Text("Ask Hermex")'
            files.append(self.put(target + "/Hermex.swift", line + ("\n" if index % 2 else "\r\n")))
        original = self.snapshot()
        preview = self.run_script("--check", status=1).stdout
        self.assertEqual(original, self.snapshot())
        self.assertEqual(preview, self.run_script().stdout)
        for file in files:
            self.assertIn(file.relative_to(self.root).as_posix(), preview)
            self.assertEqual(file.read_bytes(), original[file].replace(b"Hermex", b"OMH"))
        changed = self.snapshot()
        self.assertEqual(self.run_script().stdout, "")
        self.assertEqual(self.run_script("--check").stdout, "")
        self.assertEqual(changed, self.snapshot())

    def test_swift_structure(self):
        expected = r'''import Hermex
struct Hermex {
    // Text("Hermex")
    /* Hermex /* "Hermex" */ Hermex */
    let pattern = #/"Hermex"/#
    Text("OMH \(f("OMH", nested: g(")"))) OMH")
    Text(#"OMH \#(f(#"OMH"#)) OMH"#)
    Text("""
    OMH \"quoted\" \(f("OMH"))
    OMH
    """)
    Text("An OMH, an OMH!\nOMH")
    Text("OMH and hermex-push, hermex-screen, HermexPushPlugin, Hermex.swift")
    Text("OMH (Hermex://Hermex) OMH")
    Text("OMH is an unofficial fork of Hermex by the original author.")
    Text("Copyright Hermex")
    Text("If an earlier Hermex 2.0 build created it, use OMH.")
}'''
        file = self.put("HermesMobile/Hermex.swift", expected.replace("OMH", "Hermex")
                        .replace("Hermex is an unofficial", "OMH is an unofficial")
                        .replace("An Hermex, an Hermex!", "A Hermex, a Hermex!"))
        self.run_script()
        self.assertEqual(file.read_bytes(), expected.encode())

    def test_uppercase_and_interpolated_copy_match_catalog(self):
        label = self.put("HermesMobile/Header.swift", '.accessibilityLabel("HERMEX")')
        text = self.put("HermesMobile/Title.swift", r'Text("Hermex \(String(localized: "Ask Hermex")) Hermex")')
        catalog = self.put("HermesMobile/Localizable.xcstrings",
                           '{"strings":{"HERMEX":{"localizations":{"en":{"stringUnit":{"value":"HERMEX"}}}},"Ask Hermex":{}}}')
        self.run_script()
        self.assertEqual(label.read_text(), '.accessibilityLabel("OMH")')
        self.assertEqual(text.read_text(), r'Text("OMH \(String(localized: "Ask OMH")) OMH")')
        self.assertEqual(catalog.read_text(),
                         '{"strings":{"OMH":{"localizations":{"en":{"stringUnit":{"value":"OMH"}}}},"Ask OMH":{}}}')

    def test_machine_literals(self):
        text = r'''enum Client: String { case app = "Hermex" }
let object = ["Hermex": true]
let key = object["Hermex"]
let raw = Client(rawValue: "Hermex")
let env = ProcessInfo.processInfo.environment["Hermex"]
let name = getenv("Hermex")
let log = Logger(subsystem: "Hermex", category: "Hermex")
let prefsKey = "Hermex"
UserDefaults.standard.set(true, forKey: "Hermex")
@AppStorage("Hermex") var pref = false
parts.scheme = "Hermex"
let json = #"{"name":"Hermex"}"#
let file = "Hermex Video.mp4"
let id = "HERMEX_NAME"
let product = "Hermex_ID"
let entry = ["name": .string("Hermex")]
Text("Hermex://Hermex")
Text("Hermex").accessibilityIdentifier("Hermex")
'''
        file = self.put("HermesMobile/Machine.swift", text)
        self.run_script()
        self.assertEqual(file.read_bytes(), text.replace('Text("Hermex")', 'Text("OMH")').encode())

    def test_exclusions(self):
        for path in ["LICENSE", "docs/Hermex.swift", "HermesMobileTests/Fixtures/Info.plist",
                     "HermesMobile/ThirdPartyNotices.swift", "HermesMobile/Resources/LICENSE",
                     "HermesMobileTests/Fixtures/Server.swift", "HermesMobileTests/Fixtures/Raw.json"]:
            self.put(path, 'Text("Hermex")\n<key>CFBundleName</key><string>Hermex</string>')
        self.put("HermesMobile/HermesKanbanClient.swift", 'reason: "Reclaimed from Hermex"\nreason: "Run stopped from Hermex"')
        self.put("HermesMobileTests/APIClientMemoryEndpointTests.swift", '"Hermex builds in Swift 5 mode."')
        self.put("HermesMobileTests/HermesKanbanClientTests.swift", '"browsing stays local to Hermex"')
        self.put("HermesMobileTests/APIClientTTSTests.swift", 'text: "Hello from Hermex."')
        original = self.snapshot()
        self.run_script()
        self.assertEqual(original, self.snapshot())

    def test_agent_copy(self):
        self.put("HermesMobile/HermesREST.swift", 'let prompt = "You are chatting with the user through Hermex"')
        self.put("HermesMobile/DeviceAccessResponder.swift", '.unavailable("Hermex cannot do this yet.")')
        self.put("HermesMobile/DeviceHealth.swift", '.unavailable("The user does not let Hermex log")')
        self.put("HermesMobile/HermesThemeRequest.swift", 'refusal("Hermex has no mono accent.")')
        self.put("HermesMobile/DeviceContacts.swift", 'data["note"] = .string("The user lets Hermex see only some contacts.")')
        original = self.snapshot()
        self.run_script()
        for file, data in original.items():
            if file.suffix == ".swift":
                self.assertEqual(file.read_bytes(), data.replace(b"Hermex", b"OMH"))

    def test_catalogs_and_matching_swift(self):
        expected = r'''{"sourceLanguage":"en", "strings" : {
 "Hermex 2.0" : {"localizations":{"de":{"stringUnit":{"value":"Hermex 2.0"}}}},
 "Ask OMH" : {"comment":"Hermex", "localizations":{
 "ko":{"stringUnit":{"state":"translated","value":"OMH는 OMH가 OMH를 OMH와 OMH로"}},
 "es":{"stringUnit":{"value":"a OMH"}},
 "en":{"variations":{"plural":{"other":{"stringUnit":{"value":"An OMH, a\u0062c, an OMH!"}}}}}
 }},
 "OMH is a fork of Hermex by the author":{"localizations":{"ko":{"stringUnit":{"value":"Hermex의 포크"}}}}
}, "version":"1.0"}'''.replace("\n", "\r\n")
        source = expected.replace("OMH", "Hermex").replace("Hermex is a fork", "OMH is a fork")
        source = source.replace("An Hermex", "A Hermex").replace("an Hermex", r"a \u0048ermex")
        source = source.replace("는 Hermex가 Hermex를 Hermex와 Hermex로", "은 Hermex이 Hermex을 Hermex과 Hermex으로")
        catalogs = [self.put("HermesMobile/Resources/" + name + ".xcstrings", source)
                    for name in ("Localizable", "AppShortcuts", "OMH")]
        swift = self.put("HermesMobile/Ask.swift", 'String(localized: "Ask Hermex")')
        self.run_script()
        self.assertEqual(swift.read_bytes(), b'String(localized: "Ask OMH")')
        for file in catalogs:
            self.assertEqual(file.read_bytes(), expected.encode())

    def test_collision_precedes_all_writes(self):
        self.put("HermesMobile/A.swift", 'Text("Hermex")')
        self.put("HermesMobile/A.xcstrings", '{"strings":{"Hermex":{}}}')
        self.put("HermesShareExtension/Z.xcstrings", r'{"strings":{"a Hermex":{},"an \u004fMH":{}}}')
        original = self.snapshot()
        for args in [("--check",), ()]:
            error = self.run_script(*args, status=2).stderr
            self.assertIn("collision", error)
            self.assertIn("Z.xcstrings", error)
            self.assertEqual(original, self.snapshot())

    def test_plist(self):
        expected = """<plist><dict>
<!-- <key>CFBundleName</key><string>Hermex</string> -->
<key>CFBundleDisplayName</key>\r\n\t<string>OMH</string>
<key>NSCameraUsageDescription</key><string>OMH &amp; photos</string>
<key>CFBundleURLSchemes</key><array><string>Hermex</string></array>
<key>CFBundleIdentifier</key><string>Hermex</string>
</dict></plist>"""
        file = self.put("HermesMobile/Info.plist", expected.replace("OMH", "Hermex"))
        self.run_script()
        self.assertEqual(file.read_bytes(), expected.encode())


if __name__ == "__main__":
    unittest.main()
