"""Exercise the upstream collector in forced-MOST mode with local calibration."""
from pathlib import Path
import os
import socket
import subprocess
import time
import threading
import unittest

WORKER=Path(__file__).resolve().parents[1]/'build/test-boost-configurable'

class ConfigurableMost(unittest.TestCase):
    def test_profile_cadence_does_not_poll_every_did_each_tick(self):
        frames,log=self.collect(111,extra=('--session',))
        import re
        counts=dict((key,int(value)) for key,value in re.findall(r'(22[0-9A-F]{4})=(\d+)',log))
        self.assertGreater(counts['224205'],2)
        self.assertLess(counts['224205'],30)
        self.assertLess(counts['225889'],12)
        self.assertLess(counts['224A49'],12)
        self.assertLess(counts['22586F'],8)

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
            result=subprocess.run([str(WORKER),'--transport','most','--no-trans','--cycles','40','--trace'],
                env=dict(os.environ,BOOST_MOST_FAKE='up'),capture_output=True,timeout=6)
            self.assertEqual(result.returncode,0)
            self.assertNotIn('FAKE_MOST_CLOSE',result.stderr.decode())
            self.assertNotIn('MOST connected',result.stderr.decode())

    def test_occupied_most_lock_still_blocks_reads_with_busy_activity_marker(self):
        for busy_activity in (False,True):
            with self.subTest(busy_activity=busy_activity), socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as most, socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as activity:
                most.bind(('127.0.0.1',42875))
                if busy_activity: activity.bind(('127.0.0.1',42871))
                result=subprocess.run([str(WORKER),'--transport','most','--no-trans','--cycles','40','--trace'],
                    env=dict(os.environ,BOOST_MOST_FAKE='up'),capture_output=True,timeout=5)
                self.assertEqual(result.returncode,0)
                self.assertNotIn('FAKE_MOST_CLOSE',result.stderr.decode())
                self.assertNotIn('MOST connected',result.stderr.decode())

    def collect(self, mask, diesel=False, mode='up', extra=()):
        frames=[]
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as udp:
            udp.bind(('127.0.0.1',0));udp.settimeout(.1)
            args=[str(WORKER),'--transport','most','--no-trans','--signals',str(mask),'--udp-port',str(udp.getsockname()[1]),'--cycles','40','--trace']
            if diesel: args.append('--diesel')
            args.extend(extra)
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
        return frames,err.decode()

    def test_forced_most_ignores_a_reachable_hsfz_endpoint(self):
        with socket.socket() as server:
            server.bind(('127.0.0.1',0));server.listen();server.settimeout(.1)
            frames,log=self.collect(1<<10,extra=('--host','127.0.0.1','--port',str(server.getsockname()[1])))
            self.assertIn('transport: MOST',log)
            self.assertTrue(any(mask&(1<<10) for mask,values in frames))
            with self.assertRaises(socket.timeout): server.accept()

    def test_captured_n20_conversions_survive_the_transport_change(self):
        frames,log=self.collect(111)
        best=max(frames,key=lambda item:item[0].bit_count())
        self.assertEqual(best[0],111)
        for slot,value in ((0,(98.6015625-98.53515625)*.145037738),
                           (1,4119*16/65535*14.7),(2,-2),(3,33),(5,102.6),(6,2.517)):
            self.assertAlmostEqual(best[1][slot],value,places=5)
        for request in ('010C','010D','0105','015C','22DA12','2256D7'):
            self.assertIn(request+'=0 ',log)

    def test_unvalidated_profile_fails_before_diagnostics(self):
        for profile in ('b48','n13','invalid'):
            result=subprocess.run([str(WORKER),'--transport','most','--profile',profile,'--cycles','1'],
                env=dict(os.environ,BOOST_MOST_FAKE='up'),capture_output=True,timeout=3)
            self.assertNotEqual(result.returncode,0)
            self.assertNotIn('FAKE_MOST_CLOSE',result.stderr.decode())

    def test_auto_profile_keeps_identification_guard(self):
        frames,log=self.collect(111,mode='auto-n20',extra=('--profile','auto'))
        self.assertTrue(any(mask&1 for mask,values in frames))
        for mode in ('up','auto-conflict','auto-b48'):
            result=subprocess.run([str(WORKER),'--transport','most','--profile','auto','--cycles','1'],
                env=dict(os.environ,BOOST_MOST_FAKE=mode),capture_output=True,timeout=4)
            self.assertNotEqual(result.returncode,0)
            self.assertIn('224205=0 ',result.stderr.decode())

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

    def test_profile_sentinels_are_not_reinterpreted_by_upstream_scaling(self):
        frames,log=self.collect((1<<2)|(1<<3)|(1<<6),mode='sentinels')
        self.assertFalse(any(mask for mask,values in frames))
        self.assertIn('payload=FF unavailable',log)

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
