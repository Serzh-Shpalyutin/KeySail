import base64
import importlib.util
import pathlib
import unittest
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location('appcast', pathlib.Path(__file__).parents[1] / 'create-appcast.py')
appcast = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appcast)

class AppcastTests(unittest.TestCase):
    def setUp(self):
        self.args = ['0.9.0', '76', '15.0', 'KeySail-0.9.0-arm64-unnotarized.dmg', base64.b64encode(bytes(64)).decode(), '100', 'Текст <script> & исправления']

    def test_exact_stable_metadata_and_escaped_notes(self):
        parsed = ET.fromstring(appcast.render(*self.args))
        channel = parsed.find('channel')
        self.assertEqual(channel.findtext(appcast.tag('bundleIdentifier')), 'local.keysail.community')
        item = channel.find('item')
        self.assertEqual(item.findtext(appcast.tag('version')), '76')
        self.assertEqual(item.findtext(appcast.tag('shortVersionString')), '0.9.0')
        self.assertEqual(item.findtext(appcast.tag('minimumSystemVersion')), '15.0')
        desc = item.find('description')
        self.assertEqual(desc.get(appcast.tag('format')), 'plain-text')
        self.assertEqual(desc.text, self.args[-1])
        self.assertEqual(len(desc), 0)
        enclosure = item.find('enclosure')
        self.assertEqual(enclosure.get('url'), 'https://github.com/Serzh-Shpalyutin/KeySail/releases/download/v0.9.0/KeySail-0.9.0-arm64-unnotarized.dmg')
        self.assertEqual(enclosure.get(appcast.tag('edSignature')), self.args[4])
        self.assertEqual(enclosure.get('length'), '100')

    def test_refuses_unstable_or_wrong_asset_and_invalid_signature(self):
        for index, value in [(0,'0.9.0-beta'),(1,'76beta'),(2,'fifteen'),(3,'https://untrusted.invalid/update.dmg'),(3,'KeySail-0.9.1-arm64-unnotarized.dmg'),(4,'bad'),(5,'0')]:
            args = self.args.copy()
            args[index] = value
            with self.subTest(index=index, value=value), self.assertRaises(ValueError):
                appcast.render(*args)

if __name__ == '__main__':
    unittest.main()
