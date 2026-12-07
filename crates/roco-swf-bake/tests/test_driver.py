"""Native process/caching boundaries; use real OS children, no renderer mocks."""
import importlib.util
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location("swf_gaf_driver", ROOT / "scripts/swf-to-gaf.py")
DRIVER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(DRIVER)


class NativeDriverTests(unittest.TestCase):
    def test_json_stdout_stays_parseable_when_tool_reports_diagnostics(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            runner = DRIVER.Runner(Path(temporary), 5)
            result = runner.run([sys.executable, "-c", "import sys;print('{\"ok\":true}');print('diagnostic',file=sys.stderr)"], capture=True)
            self.assertEqual(DRIVER.json.loads(result), {"ok": True})
            self.assertEqual((Path(temporary) / "process-1.stderr.log").read_text().strip(), "diagnostic")

    def test_corrupt_cache_inventory_recovers_from_source_and_preserves_evidence(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            root = Path(temporary)
            phase = root / "source"
            def produce(path):
                (path / "source.xml").write_text("valid")
            DRIVER.cached_phase(phase, produce)
            phase.with_suffix(".inventory.json").write_text("{interrupted")
            DRIVER.cached_phase(phase, produce)
            self.assertEqual((phase / "source.xml").read_text(), "valid")
            self.assertEqual(phase.with_suffix(".inventory.invalid.json").read_text(), "{interrupted")

    def test_failed_phase_retries_preserving_an_independent_validated_prerequisite(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            root = Path(temporary)
            source = root / "source"
            calls = []
            def good(path):
                calls.append("source")
                (path / "source.xml").write_text("validated")
            DRIVER.cached_phase(source, good)
            def failure(path):
                (path / "partial").write_text("incomplete")
                raise ValueError("export interrupted")
            with self.assertRaisesRegex(ValueError, "interrupted"):
                DRIVER.cached_phase(root / "export", failure)
            DRIVER.cached_phase(source, good)
            self.assertEqual(calls, ["source"])
            DRIVER.cached_phase(root / "export", lambda path: (path / "complete").write_text("done"))
            self.assertFalse((root / "export/partial").exists())
            self.assertTrue((root / "export/complete").is_file())

    def test_source_modification_invalidates_only_its_phase(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            root = Path(temporary)
            calls = []
            def produce(path):
                calls.append(1)
                (path / "part").write_text("original")
            DRIVER.cached_phase(root / "phase", produce)
            (root / "phase/part").write_text("changed")
            DRIVER.cached_phase(root / "phase", produce)
            self.assertEqual(len(calls), 2)
            self.assertEqual((root / "phase/part").read_text(), "original")

    def test_nonzero_child_is_waited_and_failure_log_is_available(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            runner = DRIVER.Runner(Path(temporary), 5)
            with self.assertRaisesRegex(ValueError, "exited 7"):
                runner.run([sys.executable, "-c", "print('failed prerequisite'); raise SystemExit(7)"])
            self.assertIsNone(runner.active)
            self.assertIn("failed prerequisite", (Path(temporary) / "process-1.log").read_text())
            runner.stop()
            self.assertEqual(runner.run([sys.executable, "-c", "print('retry')"], capture=True).strip(), b"retry")

    @unittest.skipUnless(sys.platform == "linux", "Linux process-group evidence; other hosts require separate validation")
    def test_timeout_stops_descendants_and_restores_admission(self):
        with tempfile.TemporaryDirectory(prefix="roco-swf-bake-test-") as temporary:
            root = Path(temporary)
            runner = DRIVER.Runner(root, 1)
            child_source = (
                "import subprocess,sys,time,pathlib,os; "
                "p=subprocess.Popen([sys.executable,'-c','import time; time.sleep(120)']); "
                "pathlib.Path(sys.argv[1]).write_text(str(p.pid)); time.sleep(120)"
            )
            with self.assertRaises(subprocess.TimeoutExpired):
                runner.run([sys.executable, "-c", child_source, str(root / "pid")])
            self.assertIsNone(runner.active)
            pid = int((root / "pid").read_text())
            # Linux may retain an adopted zombie briefly; it cannot execute.
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                status = Path(f"/proc/{pid}/stat")
                if not status.exists() or status.read_text().split()[2] == "Z":
                    break
                time.sleep(0.01)
            else:
                os.kill(pid, signal.SIGKILL)
                self.fail("owned child descendant survived its supervisor deadline")
            self.assertEqual(runner.run([sys.executable, "-c", "print('available')"], capture=True).strip(), b"available")


if __name__ == "__main__":
    unittest.main()
