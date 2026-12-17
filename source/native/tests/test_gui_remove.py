"""Run the actual GUI removal transaction, including rollback and race checks."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[3]

class Removal(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build = tempfile.TemporaryDirectory()
        cls.helper = Path(cls.build.name) / 'fileops'
        subprocess.run(['cc', '-std=c99', '-Wall', '-Wextra', '-Werror',
                        str(ROOT / 'source/native/fileops.c'), '-o', str(cls.helper)], check=True)

    @classmethod
    def tearDownClass(cls):
        cls.build.cleanup()

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / 'run').mkdir()
        shutil.copyfile(self.helper, self.root / 'run/fileops')
        (self.root / 'run/fileops').chmod(0o700)
        for name in ('A', 'B'):
            app = self.root / 'Plugins' / name
            app.mkdir(parents=True)
            (app / f'{name}.manifest').write_text(f'<plugin><name>{name}</name></plugin>\n')
            (app / '.settings').write_bytes(b'preserve\x00\xff')
        self.script = (ROOT / '.local/gui-tests/remove.sh').read_text().replace('/GUI_TEST_ROOT', str(self.root))

    def run_script(self):
        return subprocess.run(['sh'], input=self.script, text=True, capture_output=True, timeout=5)

    def test_removal_keeps_complete_folders_and_hidden_settings(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('EVO_GUI_REMOVED', result.stdout)
        for name in ('A', 'B'):
            self.assertFalse((self.root / 'Plugins' / name).exists())
            self.assertEqual((self.root / 'run/removed' / name / '.settings').read_bytes(), b'preserve\x00\xff')
        self.assertFalse((self.root / 'lock').exists())
        self.assertEqual((self.root / 'run/STATUS').read_text().strip(), 'removed')

    def test_modified_manifest_refuses_entire_removal(self):
        (self.root / 'Plugins/B/B.manifest').write_text('changed')
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertTrue((self.root / 'Plugins/A').exists())
        self.assertTrue((self.root / 'Plugins/B').exists())
        self.assertFalse((self.root / 'lock').exists())

    def test_symlink_refused(self):
        (self.root / 'Plugins/A').rename(self.root / 'original')
        (self.root / 'Plugins/A').symlink_to(self.root / 'original', target_is_directory=True)
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertTrue((self.root / 'original/A.manifest').exists())

    def test_plugin_root_symlink_refused(self):
        (self.root / 'Plugins').rename(self.root / 'original-plugins')
        (self.root / 'Plugins').symlink_to(self.root / 'original-plugins', target_is_directory=True)
        self.assertNotEqual(self.run_script().returncode, 0)
        self.assertTrue((self.root / 'original-plugins/A').is_dir())
        self.assertTrue((self.root / 'original-plugins/B').is_dir())

    def test_second_move_failure_restores_first_folder(self):
        helper = self.root / 'run/fileops'
        helper.rename(self.root / 'real-helper')
        helper.write_text('#!/bin/sh\nif test "$1" = move && test "$2" = "' + str(self.root / 'Plugins/B') + '"; then exit 1; fi\nexec "' + str(self.root / 'real-helper') + '" "$@"\n')
        helper.chmod(0o700)
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.root / 'Plugins/A').is_dir())
        self.assertTrue((self.root / 'Plugins/B').is_dir())
        self.assertFalse((self.root / 'lock').exists())
        self.assertEqual((self.root / 'run/STATUS').read_text().strip(), 'rolledback')

    def test_failed_rollback_status_retains_lock(self):
        helper = self.root / 'run/fileops'
        helper.rename(self.root / 'real-helper')
        real = str(self.root / 'real-helper')
        helper.write_text('#!/bin/sh\nif test "$1" = move && test "$2" = "' + str(self.root / 'Plugins/B') + '"; then\n"' + real + '" move "' + str(self.root / 'run/STATUS') + '" "' + str(self.root / 'run/old-status') + '"\nmkdir "' + str(self.root / 'run/STATUS') + '"\nexit 1\nfi\nexec "' + real + '" "$@"\n')
        helper.chmod(0o700)
        result = self.run_script()
        self.assertNotEqual(result.returncode, 0)
        self.assertTrue((self.root / 'Plugins/A').is_dir())
        self.assertTrue((self.root / 'Plugins/B').is_dir())
        self.assertTrue((self.root / 'lock').exists())
        self.assertIn('lock retained', result.stderr)

if __name__ == '__main__':
    unittest.main()
