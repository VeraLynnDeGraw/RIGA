"""Run beside riga.zsh: python3 -m unittest -v test_riga"""
import os, subprocess, tempfile, unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("riga.zsh")
HW = "class/hwmon/hwmon0/"
BAT = "class/power_supply/BAT0/"
GPU = "bus/pci/devices/0000:01:00.0/"
GOOD = {HW + "temp1_input": "50000", HW + "fan1_input": "2000",
        BAT + "voltage_now": "15000000", BAT + "capacity": "80",
        BAT + "status": "Charging"}


class AgentTests(unittest.TestCase):
    def run_agent(self, files, state="suspended", smi="60, 5, 12.5, [N/A]", cmd="once", answer=""):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            files = {**files, GPU + "vendor": "0x10de", GPU + "class": "0x030200",
                     GPU + "power/runtime_status": state}
            for name, text in files.items():
                p = root / "sys" / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(text)
            fake = root / "bin/nvidia-smi"  # never touches a real GPU
            fake.parent.mkdir()
            fake.write_text(f"#!/bin/sh\ntouch '{d}/called'\necho '{smi}'\n")
            fake.chmod(0o755)
            ppc = root / "bin/powerprofilesctl"
            ppc.write_text(f"#!/bin/sh\n[ $1 = get ] && echo balanced || echo \"$2\" >> '{d}/profiles'\n")
            ppc.chmod(0o755)
            env = {**os.environ, "RIG_GUARD_ROUNDS": "1", "RIG_SYS": f"{d}/sys", "XDG_STATE_HOME": d,
                   "PATH": f"{d}/bin:{os.environ['PATH']}"}
            for key in ("RIG_TEMP_WARN_C", "RIG_TEMP_CRIT_C"):
                env.pop(key, None)
            r = subprocess.run(["zsh", str(SCRIPT), cmd], env=env, input=answer,
                               capture_output=True, text=True, timeout=30)
            log = root / "profiles"
            self.profiles = log.read_text().split() if log.exists() else []
            return r.returncode, r.stdout, (root / "called").exists()

    def test_healthy(self):
        self.assertEqual(self.run_agent(GOOD)[0], 0)

    def test_no_sensors(self):
        self.assertEqual(self.run_agent({})[0], 3)

    def test_zero_volts(self):
        self.assertEqual(self.run_agent({**GOOD, BAT + "voltage_now": "0"})[0], 2)

    def test_stopped_fan(self):
        self.assertEqual(self.run_agent({**GOOD, HW + "fan1_input": "0"})[0], 1)

    def test_missing_charge(self):
        files = {k: v for k, v in GOOD.items() if k != BAT + "capacity"}
        self.assertEqual(self.run_agent(files)[0], 3)

    def test_one_bad_sensor(self):
        self.assertEqual(self.run_agent({**GOOD, HW + "temp2_input": ""})[0], 3)

    def test_thresholds(self):
        for temp, code in [(84, 0), (85, 1), (94, 1), (95, 2)]:
            with self.subTest(temp=temp):
                files = {**GOOD, HW + "temp1_input": str(temp * 1000)}
                self.assertEqual(self.run_agent(files)[0], code)

    def test_sleeping_gpu_not_queried(self):
        self.assertFalse(self.run_agent(GOOD)[2])

    def test_active_gpu(self):
        code, out, called = self.run_agent(GOOD, "active", "96, 40, 50.0, [N/A]")
        self.assertTrue(called)
        self.assertEqual(code, 2)
        self.assertIn("GPU load", out)

    def test_guard_switches_and_restores(self):
        hot = {**GOOD, HW + "temp1_input": "90000"}
        self.run_agent(hot, cmd="guard", answer="y\n")
        self.assertEqual(self.profiles, ["power-saver", "balanced"])

    def test_guard_respects_no(self):
        hot = {**GOOD, HW + "temp1_input": "90000"}
        self.run_agent(hot, cmd="guard", answer="n\n")
        self.assertEqual(self.profiles, [])

    def test_battery_target_ignores_other_faults(self):
        files = {**GOOD, HW + "fan1_input": "0"}
        code, out, _ = self.run_agent(files, cmd="battery")
        self.assertEqual(code, 0)
        self.assertNotIn("fan1", out)
        self.assertEqual(self.run_agent(files, cmd="fans")[0], 1)

    def test_missing_target_is_unknown(self):
        self.assertEqual(self.run_agent({}, cmd="fans")[0], 3)

    def test_audit(self):
        code, out, _ = self.run_agent({**GOOD, BAT + "voltage_now": "0"}, cmd="audit")
        self.assertEqual(code, 2)
        self.assertIn("Audit saved", out)


if __name__ == "__main__":
    unittest.main()
