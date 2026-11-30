"""Run the actual generated SCP transactions against a simulated system disk."""
import os
import hashlib
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[3]
FIXTURES=ROOT/'.local/scp-tests'

class SystemScpTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.build=tempfile.TemporaryDirectory()
        cls.helper=Path(cls.build.name)/'fileops'
        subprocess.run(['cc','-std=c99','-Wall','-Wextra','-Werror',str(ROOT/'source/native/fileops.c'),'-o',str(cls.helper)],check=True)

    @classmethod
    def tearDownClass(cls): cls.build.cleanup()

    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.addCleanup(self.temp.cleanup)
        self.root=Path(self.temp.name)
        self.system=self.root/'system';(self.system/'bin').mkdir(parents=True)
        self.run=self.root/'run';self.run.mkdir()
        (self.root/'platform').mkdir()
        (self.system/'var/tmp').mkdir(parents=True)
        self.target=self.system/'bin/scp'
        self.tools=self.root/'tools';self.tools.mkdir()
        for command in ('cat','chmod','mkdir','sh'):
            (self.tools/command).symlink_to(shutil.which(command))
        link=self.tools/'ln'
        link.write_text('#!/bin/sh\nif test "${EVO_TEST_LINK_RACE:-0}" = 1; then echo external > "$2"; exit 1; fi\nexec '+shutil.which('ln')+' "$@"\n')
        link.chmod(0o755)
        dd=self.tools/'dd'
        dd.write_text('#!/bin/sh\nif test "${EVO_TEST_DD_FAIL:-0}" = 1; then echo "No space left on device" >&2; exit 1; fi\nexec '+shutil.which('dd')+' "$@"\n')
        dd.chmod(0o755)
        mount=self.tools/'mount'
        mount.write_text('#!/bin/sh\necho "$*" >> "$EVO_TEST_MOUNT_LOG"\nif test "${EVO_TEST_RO_FAIL:-0}" = 1 && test "$3" = ro; then exit 1; fi\n')
        mount.chmod(0o755)
        uname=self.tools/'uname'
        uname.write_text('#!/bin/sh\necho "${EVO_TEST_NODE:-hu-omap}"\n');uname.chmod(0o755)
        shutil.copy2(self.helper,self.run/'fileops')
        shutil.copyfile(FIXTURES/'scp',self.run/'scp')

    def execute(self,mode,**environment):
        text=(FIXTURES/f'{mode}.sh').read_text()
        text=text.replace('/EVO_TEST',str(self.root)).replace('/fs/sda0',str(self.system))
        text=text.replace("'/bin/scp'",f"'{self.target}'")
        text=text.replace('/opt/hmi/ID5/data/ro',str(self.root/'platform'))
        return subprocess.run(['/bin/sh','-c',text],capture_output=True,timeout=5,
            env=dict(os.environ,PATH=f'{self.system}/bin:{self.tools}',EVO_TEST_MOUNT_LOG=str(self.root/'mount.log'),**environment))

    def install(self):
        result=self.execute('install')
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(self.target.read_bytes(),(FIXTURES/'scp').read_bytes())
        self.assertEqual(self.target.stat().st_mode&0o777,0o755)
        self.assertEqual((self.run/'STATUS').read_text().strip(),'installed')
        self.assertTrue((self.root/'mount.log').read_text().splitlines()[-1].startswith('-o remount ro '))

    def test_install_and_remove_without_hmi_restart(self):
        self.install()
        result=self.execute('uninstall')
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertFalse(self.target.exists())
        self.assertEqual((self.run/'STATUS').read_text().strip(),'uninstalled')
        backups=list(self.system.glob('bin/.id6-scp-*/removed-scp'))
        self.assertEqual(len(backups),1)
        self.assertEqual(backups[0].read_bytes(),(FIXTURES/'scp').read_bytes())

    def test_existing_scp_is_never_replaced_or_remounted(self):
        original=b'#!/bin/sh\nexit 0\n'
        self.target.write_bytes(original);self.target.chmod(0o755)
        result=self.execute('install')
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn(b'EVO_SCP_EXISTING',result.stdout)
        self.assertEqual(self.target.read_bytes(),original)
        self.assertFalse((self.root/'mount.log').exists())

    def test_non_executable_file_and_dangling_link_are_not_overwritten(self):
        for symlink in (False,True):
            with self.subTest(symlink=symlink):
                if symlink:self.target.symlink_to(self.root/'absent')
                else:self.target.write_text('keep')
                result=self.execute('install')
                self.assertNotEqual(result.returncode,0)
                self.assertFalse((self.root/'mount.log').exists())
                self.assertTrue(self.target.is_symlink() if symlink else self.target.read_text()=='keep')
                self.target.unlink()

    def test_corrupt_transfer_never_changes_system_disk(self):
        (self.run/'scp').write_text('corrupt')
        self.assertNotEqual(self.execute('install').returncode,0)
        self.assertFalse(self.target.exists())
        self.assertFalse((self.root/'mount.log').exists())

    def test_wrong_node_is_rejected_before_system_write(self):
        self.assertNotEqual(self.execute('install',EVO_TEST_NODE='hu-jacinto').returncode,0)
        self.assertFalse(self.target.exists())
        self.assertFalse((self.root/'mount.log').exists())

    def test_failed_scp_runtime_probe_rolls_back_and_restores_ro(self):
        result=self.execute('install',EVO_TEST_SCP_FAIL='1')
        self.assertNotEqual(result.returncode,0)
        self.assertFalse(self.target.exists())
        self.assertEqual((self.run/'STATUS').read_text().strip(),'rolledback')
        self.assertTrue((self.root/'mount.log').read_text().splitlines()[-1].startswith('-o remount ro '))
        self.assertFalse((self.root/'lock').exists())

    def test_modified_scp_cannot_be_uninstalled(self):
        self.install();self.target.write_text('changed externally')
        before=(self.root/'mount.log').read_bytes()
        self.assertNotEqual(self.execute('uninstall').returncode,0)
        self.assertEqual(self.target.read_text(),'changed externally')
        self.assertEqual((self.root/'mount.log').read_bytes(),before)

    def test_file_created_during_installation_is_not_overwritten_or_removed(self):
        result=self.execute('install',EVO_TEST_LINK_RACE='1')
        self.assertNotEqual(result.returncode,0)
        self.assertEqual(self.target.read_text(),'external\n')
        self.assertEqual((self.run/'STATUS').read_text().strip(),'rolledback')
        self.assertTrue((self.root/'mount.log').read_text().splitlines()[-1].startswith('-o remount ro '))

    def test_readonly_remount_failure_is_reported(self):
        result=self.execute('install',EVO_TEST_RO_FAIL='1')
        self.assertNotEqual(result.returncode,0)
        self.assertIn(b'EVO_SCP_REMOUNT_FAILED',result.stderr)

    def bootstrap(self,**environment):
        text=(FIXTURES/'bootstrap.sh').read_text().replace('/fs/sda0',str(self.system))
        text=text.replace('/opt/hmi/ID5/data/ro',str(self.root/'platform'))
        binary=self.helper.read_bytes()
        text=text.replace('count=7 ',f'count={len(binary)} ')
        text=text.replace(hashlib.sha256(b'EVOSTUB').hexdigest(),hashlib.sha256(binary).hexdigest())
        packet=binary+(FIXTURES/'bootstrap.bundle').read_bytes()[7:]
        return subprocess.run(['/bin/sh','-c',text],input=packet,capture_output=True,timeout=5,
            env=dict(os.environ,PATH=f'{self.system}/bin:{self.tools}',EVO_TEST_MOUNT_LOG=str(self.root/'mount.log'),**environment))

    def test_bootstrap_uses_system_disk_without_hmi_data_volume(self):
        result=self.bootstrap()
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertIn(b'EVO_SCP_BOOTSTRAP_TEST',result.stdout)
        self.assertFalse((self.root/'var').exists())
        self.assertTrue((self.root/'mount.log').read_text().splitlines()[-1].startswith('-o remount ro '))

    def test_bootstrap_copy_failure_still_restores_ro(self):
        result=self.bootstrap(EVO_TEST_DD_FAIL='1')
        self.assertNotEqual(result.returncode,0)
        self.assertFalse(self.target.exists())
        self.assertTrue((self.root/'mount.log').read_text().splitlines()[-1].startswith('-o remount ro '))

if __name__=='__main__':unittest.main()
