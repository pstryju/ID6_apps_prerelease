from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT=Path(__file__).resolve().parents[1]
class LogTest(unittest.TestCase):
    def test_rotation_and_symlink_refusal(self):
        with tempfile.TemporaryDirectory() as temporary:
            base=Path(temporary)
            source=base/'test.c'
            source.write_text('''#define _POSIX_C_SOURCE 200809L
#include "boost_log.h"
int main(int argc,char **argv){int i;(void)argc;(void)bd_log_start;
if(!bd_log_open_directory(argv[1]))return 2;
for(i=0;i<120000;++i){fprintf(stderr,"sample %d diagnostic payload\\n",i);bd_log_tick();}
return 0;}
''')
            exe=base/'test'
            subprocess.run(['cc','-std=c99','-Wall','-Wextra','-Werror','-I'+str(ROOT/'src'),str(source),'-o',str(exe)],check=True)
            directory=base/'logs'
            subprocess.run([str(exe),str(directory)],check=True)
            files=list(directory.glob('*.log'))
            self.assertEqual(len(files),4)
            self.assertLess(sum(p.stat().st_size for p in files),4*(256*1024+100))
            link=base/'link';link.symlink_to(directory,target_is_directory=True)
            self.assertEqual(subprocess.run([str(exe),str(link)]).returncode,2)
if __name__=='__main__':unittest.main()
