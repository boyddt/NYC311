"""Unit tests for default_month_window; no network or database needed.

Run from this directory:  python -m unittest test_default_month_window -v
pymysql is imported at the top of reconcile_counts.py, so a stand-in module is
registered when the real one is absent (as on a machine without the driver).
"""

import sys
import types
import unittest
from datetime import date

try:
    import pymysql  # noqa: F401
except ImportError:
    sys.modules["pymysql"] = types.ModuleType("pymysql")

from reconcile_counts import default_month_window


class DefaultMonthWindowTest(unittest.TestCase):
    def test_mid_year_includes_current_month(self) -> None:
        self.assertEqual(default_month_window(date(2026, 11, 19)),
                         ("2026-01-01", "2026-12-01"))

    def test_old_hardcoded_value_reproduced_in_september(self) -> None:
        self.assertEqual(default_month_window(date(2026, 9, 30)),
                         ("2026-01-01", "2026-10-01"))

    def test_december_rolls_over_to_next_january(self) -> None:
        self.assertEqual(default_month_window(date(2026, 12, 31)),
                         ("2026-01-01", "2027-01-01"))

    def test_january_first_has_one_month(self) -> None:
        self.assertEqual(default_month_window(date(2027, 1, 1)),
                         ("2027-01-01", "2027-02-01"))

    def test_leap_year_february_29(self) -> None:
        self.assertEqual(default_month_window(date(2028, 2, 29)),
                         ("2028-01-01", "2028-03-01"))

    def test_non_leap_february_28(self) -> None:
        self.assertEqual(default_month_window(date(2027, 2, 28)),
                         ("2027-01-01", "2027-03-01"))

    def test_low_is_always_before_high_and_on_first_of_month(self) -> None:
        for month in range(1, 13):
            low, high = default_month_window(date(2026, month, 1))
            self.assertLess(low, high)
            self.assertEqual(low[5:], "01-01")
            self.assertEqual(high[8:], "01")


if __name__ == "__main__":
    unittest.main()
