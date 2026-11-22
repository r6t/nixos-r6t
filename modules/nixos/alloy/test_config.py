"""Keep login-session labels bounded without merging service identities."""

# pylint: disable=missing-class-docstring,missing-function-docstring

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent
TEMPLATE = (ROOT / "config.alloy").read_text()


class JournalLabelTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        rules = re.findall(r"\brule\s*\{([^{}]*)\}", TEMPLATE)
        selected = [rule for rule in rules if 'source_labels = ["unit"]' in rule]
        if len(selected) != 1:
            raise AssertionError("Expected one shared session-unit rule")
        cls.rule = selected[0]
        cls.regex = json.loads(re.search(r'regex\s*=\s*(".*")', cls.rule)[1])
        cls.replacement = json.loads(
            re.search(r'replacement\s*=\s*(".*")', cls.rule)[1]
        )

    def normalize(self, labels):
        result = dict(labels)
        if re.fullmatch(self.regex, result.get("unit", "")):
            result["unit"] = self.replacement
        return result

    def test_session_counter_does_not_create_distinct_streams(self):
        self.assertEqual(self.replacement, "session.scope")
        labels = {
            tuple(sorted(self.normalize({"unit": f"session-{number}.scope"}).items()))
            for number in range(2000)
        }
        self.assertEqual(labels, {(("unit", "session.scope"),)})

    def test_only_numeric_login_scopes_are_normalized(self):
        for unit in (
            "sshd.service",
            "rihealth.service",
            "network-accounting.service",
            "user@1000.service",
            "init.scope",
            "session.scope",
            "session-.scope",
            "session-name.scope",
            "session-12Xscope",
            "prefix-session-12.scope",
            "session-12.scope-extra",
        ):
            with self.subTest(unit=unit):
                self.assertEqual(self.normalize({"unit": unit}), {"unit": unit})
        self.assertEqual(self.normalize({}), {})

    def test_all_other_identity_labels_are_preserved(self):
        labels = {
            "unit": "session-7735.scope",
            "source": "incus",
            "host": "guest",
            "machine_id": "same-machine",
            "container": "same-container",
            "severity": "5",
            "transport": "syslog",
        }
        self.assertEqual(self.normalize(labels), dict(labels, unit="session.scope"))
        self.assertRegex(self.rule, r'target_label\s*=\s*"unit"')

    def test_host_and_relayed_journals_share_the_rule(self):
        reference = "relabel_rules = loki.relabel.journal.rules"
        self.assertIn(reference, TEMPLATE)
        self.assertIn(reference, (ROOT / "config.nix").read_text())
        self.assertLess(
            TEMPLATE.index('source_labels = ["__journal__systemd_unit"]'),
            TEMPLATE.index('source_labels = ["unit"]'),
        )


if __name__ == "__main__":
    unittest.main()
