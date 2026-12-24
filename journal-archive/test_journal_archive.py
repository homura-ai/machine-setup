import importlib.machinery
import importlib.util
from pathlib import Path
import tempfile
import unittest

loader = importlib.machinery.SourceFileLoader("journal_archive", str(Path(__file__).with_name("journal-archive")))
module = importlib.util.module_from_spec(importlib.util.spec_from_loader(loader.name, loader))
loader.exec_module(module)


class KeptTest(unittest.TestCase):
    def test_keeps_own_services_and_their_failures_only(self):
        with tempfile.TemporaryDirectory() as folder:
            units = Path(folder)
            for name in ("mine.service", "each@.service", "noisy.service"):
                (units / name).touch()

            def kept(**entry):
                return module.kept(entry, ["noisy.service"], units)

            self.assertEqual(kept(_SYSTEMD_USER_UNIT="mine.service", PRIORITY="6"), "mine.service")
            self.assertEqual(kept(_SYSTEMD_USER_UNIT="each@a.service"), "each@a.service")
            self.assertEqual(kept(_SYSTEMD_USER_UNIT="init.scope", USER_UNIT="mine.service", PRIORITY="3"), "mine.service")
            self.assertIsNone(kept(_SYSTEMD_USER_UNIT="init.scope", USER_UNIT="mine.service", PRIORITY="6"))
            self.assertIsNone(kept(_SYSTEMD_USER_UNIT="noisy.service"))
            self.assertIsNone(kept(_SYSTEMD_USER_UNIT="desktop.service"))
            self.assertIsNone(kept(MESSAGE="no unit"))

    def test_message_that_is_not_utf8(self):
        self.assertEqual(module.text([104, 105, 255]), "hi\ufffd")


if __name__ == "__main__":
    unittest.main()
