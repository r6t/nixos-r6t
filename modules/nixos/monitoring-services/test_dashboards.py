"""Keep the default Grafana landing page useful without changing stored state."""

# pylint: disable=missing-class-docstring,missing-function-docstring

import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent
DASHBOARDS = ROOT / "grafana/dashboards"
HOME_FILE = "nixos-systems-health.json"


class GrafanaHomeTest(unittest.TestCase):
    def test_home_is_the_same_file_as_the_provisioned_overview(self):
        source = (ROOT / "config.nix").read_text()
        self.assertIn("grafanaDashboardsDir = ./grafana/dashboards;", source)
        self.assertIn(
            "dashboards.default_home_dashboard_path = "
            f'"${{grafanaDashboardsDir}}/{HOME_FILE}";',
            source,
        )
        self.assertIn('options.path = "${grafanaDashboardsDir}";', source)

    def test_home_has_metrics_and_a_default_host_selection(self):
        home = json.loads((DASHBOARDS / HOME_FILE).read_text())
        self.assertEqual(home["uid"], "r6-nix-full")
        self.assertTrue(any(panel.get("targets") for panel in home["panels"]))
        host = next(
            item for item in home["templating"]["list"] if item["name"] == "host"
        )
        self.assertTrue(host["includeAll"])
        self.assertEqual(host["current"]["value"], host["allValue"])

    def test_home_links_to_browse_and_existing_dashboard_identities(self):
        home = json.loads((DASHBOARDS / HOME_FILE).read_text())
        urls = {link["url"] for link in home["links"]}
        self.assertIn("/dashboards", urls)
        for path in DASHBOARDS.glob("*.json"):
            dashboard = json.loads(path.read_text())
            if path.name != HOME_FILE:
                self.assertIn(f"/d/{dashboard['uid']}", urls)


class FailurePanelTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        dashboard = json.loads((DASHBOARDS / "log-explorer.json").read_text())
        panel = next(item for item in dashboard["panels"] if item["id"] == 41)
        cls.expression = panel["targets"][0]["expr"]
        quoted = r'"(?:\\.|[^"\\])*"'
        cls.filters = re.findall(r"\|~ (" + quoted + r")", cls.expression)
        cls.failure = re.compile(json.loads(cls.filters[-1]))
        replacement = re.search(
            r"regexReplaceAll (" + quoted + r") \(__line__\) (" + quoted + r")",
            cls.expression,
        )
        if replacement is None:
            raise AssertionError("Expected query-field-only formatting")
        cls.query_field = re.compile(json.loads(replacement[1]))
        cls.replacement = json.loads(replacement[2])

    def format_line(self, unit, line):
        if unit in ("loki.service", "grafana.service"):
            return self.query_field.sub(self.replacement, line)
        return line

    def test_cheap_prefilter_and_final_failure_filter_are_identical(self):
        self.assertEqual(len(self.filters), 2)
        self.assertEqual(self.filters[0], self.filters[1])
        self.assertLess(
            self.expression.index("|~"), self.expression.index("line_format")
        )
        self.assertIn(
            'if or (eq .unit "loki.service") (eq .unit "grafana.service")',
            self.expression,
        )

    def test_search_text_does_not_become_a_failure_event(self):
        query = '{host="node"} |~ "out of memory|oom-kill|panic"'
        for unit, line in (
            (
                "loki.service",
                'level=info caller=engine.go:274 msg="executing query" '
                f"query={json.dumps(query)}",
            ),
            (
                "loki.service",
                f"level=info caller=metrics.go:285 query={json.dumps(query)} status=200",
            ),
            (
                "grafana.service",
                'logger=plugin.loki level=info msg="Response received from loki" '
                f"query={json.dumps(query)} status=ok",
            ),
            (
                "grafana.service",
                'logger=plugin.loki level=error error="Get '
                r"\"http://localhost/query_range?query=%7Bout+of+memory%7Coom-kill%7D&start=1\": "
                'context canceled" status=500',
            ),
        ):
            with self.subTest(unit=unit, line=line):
                self.assertRegex(line, self.failure)
                self.assertNotRegex(self.format_line(unit, line), self.failure)

    def test_real_failures_before_or_after_query_fields_are_preserved(self):
        for unit, line in (
            ("init.scope", "loki.service: Failed with result 'oom-kill'."),
            ("kernel", "Memory cgroup out of memory: Killed process 123 (loki)"),
            ("loki.service", "fatal error: out of memory"),
            ("loki.service", 'level=error msg="out of memory" query="up"'),
            ("loki.service", 'level=error query="up" err="panic: allocation failed"'),
            (
                "grafana.service",
                'level=error error="out of memory" query="up"',
            ),
            (
                "grafana.service",
                r'error="Get \"http://localhost/query_range?query=up&start=1\": out of memory"',
            ),
            ("other.service", 'query="out of memory"'),
        ):
            with self.subTest(unit=unit, line=line):
                self.assertRegex(self.format_line(unit, line), self.failure)

    def test_escaped_query_quotes_do_not_consume_the_actual_error(self):
        line = (
            "level=error query="
            + json.dumps('selector="panic" path="C:\\logs"')
            + ' err="out of memory"'
        )
        self.assertEqual(
            self.format_line("loki.service", line),
            'level=error query=<omitted> err="out of memory"',
        )


if __name__ == "__main__":
    unittest.main()
