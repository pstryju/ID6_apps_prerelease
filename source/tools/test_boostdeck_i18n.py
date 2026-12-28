import json
from pathlib import Path
import unittest
from zipfile import ZipFile
import xml.etree.ElementTree as ET
from boostdeck_i18n import ROOT,RES

def texts(data):
    return dict(line.split('=',1) for line in data.decode('utf-8').splitlines())

class Languages(unittest.TestCase):
    def test_native_model_references_and_bilingual_coverage(self):
        root=ET.parse(ROOT/'manifests/BoostDeck.xml')
        with ZipFile(ROOT/'manifests/BoostDeck_ALL_Texts.zip') as archive:
            en=texts(archive.read('en-UK.txt'));pl=texts(archive.read('pl.txt'))
        self.assertEqual(en.keys(),pl.keys())
        for node in root.findall('.//textIdModel'):
            self.assertIn(node.get('textId'),en)
        self.assertIn('Ustawienia BoostDeck',pl.values())
        self.assertIn('Błąd',pl.values())
        self.assertEqual(root.find(".//raDataModel[@id='300']").get('modelType'),'Richtext')
        params=json.loads((RES/'parameters.json').read_text(encoding='utf-8'))
        self.assertEqual(params['en'],params['pl'])
        for caption in params['en']:
            key=next(key for key,value in en.items() if value==caption)
            self.assertEqual(pl[key],caption)
        self.assertIsNotNone(ET.parse(ROOT/'manifests/BoostDeck.manifest').find('./config/parameters/TextDBFile'))

if __name__=='__main__':unittest.main()
