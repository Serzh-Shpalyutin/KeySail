"""Deterministically format one authenticated stable KeySail release; sign afterwards."""
import base64
import datetime
import email.utils
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

SPARKLE = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', SPARKLE)

def tag(name):
    return f'{{{SPARKLE}}}{name}'

def render(version, build, minimum, asset, signature, length, notes):
    if not re.fullmatch(r'\d+\.\d+\.\d+', version) or not re.fullmatch(r'\d+', build):
        raise ValueError('stable version and numeric build required')
    if not re.fullmatch(r'\d+(\.\d+){1,2}', minimum):
        raise ValueError('invalid minimum system version')
    if asset != f'KeySail-{version}-arm64-unnotarized.dmg':
        raise ValueError('asset does not match release')
    if len(base64.b64decode(signature, validate=True)) != 64 or int(length) <= 0:
        raise ValueError('invalid signature or asset length')
    rss = ET.Element('rss', version='2.0')
    channel = ET.SubElement(rss, 'channel')
    ET.SubElement(channel, 'title').text = 'KeySail Updates'
    ET.SubElement(channel, tag('bundleIdentifier')).text = 'local.keysail.community'
    ET.SubElement(channel, 'link').text = 'https://serzh-shpalyutin.github.io/key-sail/'
    ET.SubElement(channel, 'description').text = 'Стабильные обновления KeySail'
    ET.SubElement(channel, 'language').text = 'ru'
    item = ET.SubElement(channel, 'item')
    ET.SubElement(item, 'title').text = f'KeySail {version}'
    ET.SubElement(item, tag('version')).text = build
    ET.SubElement(item, tag('shortVersionString')).text = version
    ET.SubElement(item, tag('minimumSystemVersion')).text = minimum
    ET.SubElement(item, 'pubDate').text = email.utils.format_datetime(datetime.datetime.now(datetime.timezone.utc))
    # Plain text, with no executable markup. Sparkle displays this as release notes.
    ET.SubElement(item, 'description', {tag('format'): 'plain-text'}).text = notes
    ET.SubElement(item, 'enclosure', {'url': f'https://github.com/Serzh-Shpalyutin/KeySail/releases/download/v{version}/{asset}',
        'length': str(length), 'type': 'application/octet-stream', tag('edSignature'): signature})
    ET.indent(rss, space='  ')
    return ET.tostring(rss, encoding='utf-8', xml_declaration=True)

if __name__ == '__main__':
    version, build, minimum, asset, signature, length, notes, output = sys.argv[1:]
    Path(output).write_bytes(render(version, build, minimum, asset, signature, length, Path(notes).read_text(encoding='utf-8')))
