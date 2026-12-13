"""Exercise selected channels through the actual MOST-only worker and fake DME."""
from pathlib import Path
import os
import socket
import subprocess
import time
import threading
import unittest

WORKER=Path(__file__).resolve().parents[1]/'build/test-boost-configurable'

class ConfigurableMost(unittest.TestCase):
    def test_highest_signal_bit_is_accepted_without_inventing_a_mapping(self):
        frames,log=self.collect(1<<31)
        self.assertFalse(any(mask for mask,values in frames))

    def test_occupied_activity_marker_keeps_valid_gauges(self):
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as owner:
            owner.bind(('127.0.0.1',42871))
            frames,log=self.collect(1<<10)
            self.assertIn('Collecting gauges without HUD sharing',log)
            self.assertTrue(any(mask&(1<<10) for mask,values in frames))

    def test_hud_refusing_to_yield_still_blocks_most_with_busy_activity_marker(self):
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as hud, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as activity:
            hud.bind(('127.0.0.1',42874));activity.bind(('127.0.0.1',42871))
            result=subprocess.run([str(WORKER),'--cycles','1','--trace'],
                env=dict(os.environ,BOOST_MOST_FAKE='up'),capture_output=True,timeout=6)
            self.assertEqual(result.returncode,1)
            self.assertIn('HUD still owns MOST',result.stderr.decode())
            self.assertNotIn('MOST connected',result.stderr.decode())

    def test_occupied_most_lock_still_blocks_reads_with_busy_activity_marker(self):
        for busy_activity in (False,True):
            with self.subTest(busy_activity=busy_activity), socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as most, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as activity:
                most.bind(('127.0.0.1',42875))
                if busy_activity: activity.bind(('127.0.0.1',42871))
                result=subprocess.run([str(WORKER),'--cycles','1','--trace'],
                    env=dict(os.environ,BOOST_MOST_FAKE='up'),capture_output=True,timeout=5)
                self.assertEqual(result.returncode,1)
                self.assertIn('port 42875 unavailable',result.stderr.decode())
                self.assertIn('no diagnostic connection opened',result.stderr.decode())
                self.assertNotIn('MOST connected',result.stderr.decode())

    def collect(self, mask, diesel=False, mode='up'):
        frames=[]
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as udp:
            udp.bind(('127.0.0.1',0));udp.settimeout(.1)
            args=[str(WORKER),'--signals',str(mask),'--udp-port',str(udp.getsockname()[1]),'--cycles','1','--trace']
            if diesel: args.append('--diesel')
            with subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
                                  env=dict(os.environ,BOOST_MOST_FAKE=mode)) as process:
                deadline=time.monotonic()+10
                while time.monotonic()<deadline:
                    try:
                        data=udp.recv(1024).decode().split()
                        self.assertEqual(data[0],'NBG8')
                        self.assertEqual(len(data),5+32*2)
                        frames.append((int(data[3]),[float(data[5+2*i]) for i in range(32)]))
                    except socket.timeout:
                        if process.poll() is not None: break
                out,err=process.communicate(timeout=2)
                self.assertEqual(process.returncode,0,err.decode())
        self.assertTrue(frames)
        self.assertEqual(frames[-1][0],0)
        return frames,err.decode()

    def test_only_selected_rail_and_voltage_are_queried(self):
        frames,log=self.collect((1<<5)|(1<<10))
        best=max(frames,key=lambda item:item[0].bit_count())
        self.assertEqual(best[0],(1<<5)|(1<<10))
        self.assertAlmostEqual(best[1][5],102.6)
        self.assertAlmostEqual(best[1][10],14.2)
        for query in ('224201','224205','225889','224A49','22580F','22586F','010C','010D','0105','015C','14','2F','10'):
            self.assertIn(query+'=0 ',log)
        self.assertIn('0123=1 ',log);self.assertIn('0142=1 ',log)

    def test_refused_selected_channel_is_blank(self):
        frames,log=self.collect(1<<10,mode='reject-voltage')
        self.assertFalse(any(mask for mask,values in frames))

    def test_existing_hud_is_asked_to_yield_before_most_opens(self):
        hud=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);hud.bind(('127.0.0.1',42874));hud.settimeout(3)
        requests=[]
        def release():
            try: requests.append(hud.recv(16))
            finally: hud.close()
        thread=threading.Thread(target=release);thread.start()
        frames,log=self.collect(1<<10)
        thread.join(4);self.assertFalse(thread.is_alive());self.assertEqual(requests,[b'\x01'])
        self.assertTrue(any(mask&(1<<10) for mask,values in frames))

    def test_diesel_boost_requires_fresh_independent_barometer(self):
        frames,log=self.collect(1,diesel=True)
        best=max(frames,key=lambda item:item[0])
        self.assertTrue(best[0]&1)
        self.assertAlmostEqual(best[1][0],50*.145037738,places=5)
        self.assertIn('224205=0 ',log)
        frames,log=self.collect(1,diesel=True,mode='reject-baro')
        self.assertFalse(any(mask&1 for mask,values in frames))

if __name__=='__main__': unittest.main()
