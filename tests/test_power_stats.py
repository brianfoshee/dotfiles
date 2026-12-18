import plistlib
import subprocess
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parents[1] / "power_stats.sh"

SAMPLE = """E-Cluster Online: 100%
E-Cluster HW active frequency: 2064 MHz
E-Cluster HW active residency: 100.00% (600 MHz:   0% 2064 MHz: 100%)
E-Cluster idle residency:   0.00%
CPU 0 frequency: 2064 MHz
CPU 0 active residency: 99.88% (600 MHz:   0% 2064 MHz: 100%)
CPU 0 idle residency:   0.12%
P0-Cluster HW active frequency: 1395 MHz
P0-Cluster HW active residency: 48.60% (600 MHz: 50% 3168 MHz: .58% 3228 MHz: 12%)
P1-Cluster HW active frequency: 696 MHz
CPU 9 frequency: 1069 MHz
CPU 9 active residency: 10.43% (600 MHz: .00% 3228 MHz: 69%)
CPU 9 idle residency: 89.57%
CPU Power: 2817 mW
GPU Power: 0 mW
ANE Power: 0 mW
Combined Power (CPU + GPU + ANE): 2818 mW
Current pressure level: Nominal
GPU HW active frequency: 389 MHz
GPU HW active residency: 0.07% (389 MHz: .07% 486 MHz: 0%)
GPU SW requested state: (P1 : 100% P2 :   0% P6 :   0%)
GPU idle residency: 99.93%
GPU Power: 1 mW
"""


class PowerStatsTest(unittest.TestCase):
    def render(self, function, sample):
        proc = subprocess.run(
            ["/bin/bash", "-c", 'source "$1" && "$2"', "bash", SCRIPT, function],
            input=sample,
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertEqual(proc.stderr, "")
        values = {}
        types = set()
        for line in proc.stdout.splitlines():
            if line.startswith("# TYPE "):
                _, _, metric, kind = line.split()
                self.assertEqual(kind, "gauge")
                self.assertNotIn(metric, types)
                types.add(metric)
                continue
            series, value = line.split()
            self.assertNotIn(series, values)
            self.assertIn(series.split("{")[0], types)
            values[series] = float(value)
        return values

    def test_hardware_sample(self):
        values = self.render("render_power", SAMPLE)
        for series, expected in {
            'macos_cpu_cluster_online_ratio{cluster="E"}': 1,
            'macos_cpu_cluster_idle_ratio{cluster="E"}': 0,
            'macos_cpu_cluster_active_ratio{cluster="P0"}': 0.486,
            'macos_cpu_cluster_frequency_hertz{cluster="P0"}': 1395000000,
            'macos_cpu_cluster_frequency_hertz{cluster="P1"}': 696000000,
            'macos_cpu_cluster_frequency_ratio{cluster="P0",hertz="3168000000"}': 0.0058,
            'macos_cpu_frequency_hertz{cpu="9"}': 1069000000,
            'macos_cpu_active_ratio{cpu="0"}': 0.9988,
            'macos_cpu_idle_ratio{cpu="9"}': 0.8957,
            'macos_cpu_frequency_ratio{cpu="9",hertz="3228000000"}': 0.69,
            'macos_cpu_frequency_ratio{cpu="0",hertz="600000000"}': 0,
            'macos_power_watts{component="gpu"}': 0,
            'macos_thermal_pressure{level="nominal"}': 1,
            "macos_combined_power_watts": 2.818,
            "macos_gpu_frequency_hertz": 389000000,
            "macos_gpu_active_ratio": 0.0007,
            "macos_gpu_idle_ratio": 0.9993,
            'macos_gpu_frequency_ratio{hertz="389000000"}': 0.0007,
            'macos_gpu_frequency_ratio{hertz="486000000"}': 0,
            'macos_gpu_requested_state_ratio{state="P1"}': 1,
            'macos_gpu_requested_state_ratio{state="P6"}': 0,
        }.items():
            self.assertEqual(values[series], expected, series)

    def test_missing_or_invalid_readings_are_omitted(self):
        sample = """CPU Power: 0 mW
CPU 0 frequency: unavailable
P-Cluster HW active residency: 110%
GPU idle residency: unknown
Current pressure level: Serious
"""
        self.assertEqual(
            self.render("render_power", sample),
            {
                'macos_power_watts{component="cpu"}': 0,
                'macos_thermal_pressure{level="serious"}': 1,
            },
        )

    def test_battery(self):
        data = {
            "Voltage": 12656,
            "CycleCount": 50,
            "AdapterDetails": {"Watts": 94},
            "BatteryData": {"DesignCapacity": 6195, "AppleRawMaxCapacity": 6428},
            "PowerTelemetryData": {
                "SystemLoad": 13960,
                "SystemPowerIn": 0,
                "SystemCurrentIn": 715,
                "SystemVoltageIn": 19532,
            },
            "SerialNumber": "private",
        }
        self.assertEqual(
            self.render("render_battery", plistlib.dumps([data]).decode()),
            {
                "macos_battery_voltage_volts": 12.656,
                "macos_battery_cycles": 50,
                "macos_adapter_rated_watts": 94,
                "macos_battery_design_capacity_ampere_hours": 6.195,
                "macos_battery_full_capacity_ampere_hours": 6.428,
                "macos_system_load_watts": 13.96,
                "macos_system_input_watts": 0,
                "macos_system_input_amperes": 0.715,
                "macos_system_input_volts": 19.532,
            },
        )

    def test_optional_battery_fields(self):
        for data in ([], [{"CycleCount": "unknown"}], [{"CycleCount": 0}]):
            expected = (
                {"macos_battery_cycles": 0}
                if data and data[0]["CycleCount"] == 0
                else {}
            )
            self.assertEqual(
                self.render("render_battery", plistlib.dumps(data).decode()), expected
            )
