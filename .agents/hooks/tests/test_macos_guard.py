"""Tests for the ADR-0014 exception in macos-guard.py.

Run: python3 -m unittest discover -s .agents/hooks/tests
"""

import importlib.util
import unittest
from pathlib import Path

GUARD_PATH = Path(__file__).resolve().parents[1] / "macos-guard.py"
_spec = importlib.util.spec_from_file_location("macos_guard", GUARD_PATH)
guard = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(guard)

MONITOR_FILE = "core/macos/desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift"
FLAGS_ONLY = "monitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in }"


class GlobalMonitorException(unittest.TestCase):
    def test_flags_changed_monitor_allowed_in_the_one_file(self):
        self.assertEqual(guard.inspect_text(FLAGS_ONLY, MONITOR_FILE), ("allow", None))

    def test_relative_scan_path_allowed(self):
        path = "desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift"
        self.assertEqual(guard.inspect_text(FLAGS_ONLY, path), ("allow", None))

    def test_same_code_denied_anywhere_else(self):
        decision, _ = guard.inspect_text(FLAGS_ONLY, "core/macos/Sources/ButlerMacHost/App/Hotkeys.swift")
        self.assertEqual(decision, "deny")

    def test_key_down_monitor_denied_even_in_the_one_file(self):
        text = "NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { _ in }"
        self.assertEqual(guard.inspect_text(text, MONITOR_FILE)[0], "deny")

    def test_mixed_mask_denied_in_the_one_file(self):
        text = "NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { _ in }"
        self.assertEqual(guard.inspect_text(text, MONITOR_FILE)[0], "deny")

    def test_second_unscoped_monitor_denied_in_the_one_file(self):
        text = FLAGS_ONLY + "\nNSEvent.addGlobalMonitorForEvents(matching: .any) { _ in }"
        self.assertEqual(guard.inspect_text(text, MONITOR_FILE)[0], "deny")

    def test_event_tap_denied_in_the_one_file(self):
        text = FLAGS_ONLY + "\nlet tap = CGEvent.tapCreate(tap: .cgSessionEventTap)"
        self.assertEqual(guard.inspect_text(text, MONITOR_FILE)[0], "deny")

    def test_lookalike_path_denied(self):
        path = "core/macos/desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift.bak/Evil.swift"
        self.assertEqual(guard.inspect_text(FLAGS_ONLY, path)[0], "deny")

    def test_other_rules_still_apply_in_the_one_file(self):
        text = FLAGS_ONLY + "\nlet stream = SCStream(filter: f, configuration: c, delegate: nil)"
        self.assertEqual(guard.inspect_text(text, MONITOR_FILE)[0], "deny")


if __name__ == "__main__":
    unittest.main()
