"""Check the generated RHMI picker contract without HMI or BMW libraries."""
from pathlib import Path
import tempfile
import unittest
import xml.etree.ElementTree as ET

import make_boostdeck_extended as generator


class PopupPickerTest(unittest.TestCase):
    def generate(self):
        with tempfile.TemporaryDirectory() as folder:
            source=generator.XML
            destination=Path(folder)/'BoostDeck.xml'
            destination.write_bytes(source.read_bytes())
            try:
                generator.XML=destination
                generator.update_xml()
                first=destination.read_bytes()
                generator.update_xml()
                self.assertEqual(destination.read_bytes(),first)
                return ET.fromstring(first)
            finally:
                generator.XML=source

    def test_nine_entries_open_one_popup_without_page_navigation(self):
        root=self.generate()
        config=root.find(".//hmiState[@id='500']/components")
        actions=root.find('.//actions')
        for slot in range(9):
            identifier=str(510+slot)
            self.assertIsNotNone(config.find(f"button[@action='{identifier}']"))
            self.assertIsNotNone(actions.find(f"raAction[@id='{identifier}']"))
            self.assertIsNone(root.find(f".//hmiState[@id='{identifier}']"))
        self.assertEqual(len(root.findall('.//popupHmiState')),2)
        self.assertIsNotNone(root.find(".//popupEvent[@id='551'][@target='550']"))
        self.assertIsNone(actions.find("hmiAction[@target='550']"))

    def test_all_readings_have_direct_callbacks_and_selected_models(self):
        root=self.generate()
        popup=root.find(".//popupHmiState[@id='550']")
        rows=popup.findall('.//radiobutton')
        self.assertEqual(len(rows),len(generator.SIGNALS))
        for signal,row in enumerate(rows):
            self.assertEqual(row.get('action'),str(600+signal))
            self.assertEqual(row.get('model'),str(5300+signal))
            self.assertEqual(row.get('text'),generator.SIGNALS[signal])
            self.assertIsNotNone(root.find(f".//actions/raAction[@id='{600+signal}']"))
        self.assertIsNotNone(popup.find(".//button[@action='553']"))
        self.assertIsNone(popup.find(".//label[@model='554']"))
        self.assertEqual(root.find(".//hmiState[@id='520']").get('textModel'),'118')
        self.assertIsNone(root.find(".//hmiState[@id='520']/components/label[@model='118']"))

    def test_model_and_navigation_references_are_valid(self):
        root=self.generate()
        models={node.get('id') for node in root.find('.//models')}
        states={node.get('id') for node in root.findall('.//hmiStates/*')}
        for node in root.iter():
            for attribute in ('model','textModel','imageModel'):
                if node.get(attribute):self.assertIn(node.get(attribute),models)
            if node.tag in ('hmiAction','popupEvent'):
                self.assertIn(node.get('target'),states)
        for category in ('models','hmiStates'):
            ids=[node.get('id') for node in root.find('.//'+category)]
            self.assertEqual(len(ids),len(set(ids)))

    def test_error_has_separate_popup_and_explicit_acknowledgement(self):
        root=self.generate()
        popup=root.find(".//popupHmiState[@id='560']")
        self.assertIsNotNone(popup.find(".//label[@model='562']"))
        self.assertIsNotNone(popup.find(".//button[@action='563'][@text='OK']"))
        self.assertIsNotNone(root.find(".//popupEvent[@id='561'][@target='560']"))
        self.assertIsNotNone(root.find(".//actions/raAction[@id='563']"))


if __name__=='__main__': unittest.main()
