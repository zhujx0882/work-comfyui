import os
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

before = Path.cwd()
mask = os.umask(0o077)
import qwen_voice as voice
os.umask(mask)
os.chdir(before)


class TestQueue(unittest.TestCase):
    def test_mandarin_gate_before_gpu(self):
        self.assertEqual(voice.MANDARIN, {"vivian", "serena", "uncle_fu"})
        with patch.object(voice, "prepare") as gpu:
            for name in ["Dylan", "Eric", "Aiden", "Ryan", "Ono_Anna", "Sohee", "unknown", ""]:
                with self.assertRaisesRegex(ValueError, "standard Mandarin"):
                    voice.render(voice.json.dumps({"voice": name}), [])
            gpu.assert_not_called()

    @patch("qwen_voice.time.sleep")
    def test_cold_start(self, sleep):
        with patch.object(voice, "idle", side_effect=[ConnectionRefusedError(), True]):
            self.assertIsNone(voice.readiness())
            sleep.assert_called_once_with(2)
        for status, expected in [(False, b"GPU_BUSY"), (ConnectionRefusedError(), b"QUEUE_UNAVAILABLE"),
                                 (RuntimeError("auth"), b"QUEUE_UNAVAILABLE")]:
            with patch.object(voice, "idle", side_effect=[status]*9) as idle, patch.object(voice, "prepare") as gpu:
                self.assertEqual(voice.render(voice.json.dumps(dict(voice="Serena", model=voice.MODEL, input="好")), []),expected)
                self.assertEqual(idle.call_count, 9 if isinstance(status, ConnectionRefusedError) else 1)
                gpu.assert_not_called()

    def test_directions(self):
        moods = ["自然", "轻声", "急切", "愤怒", "哽咽", "释然", "喜悦"]
        self.assertEqual(len({voice.direction(m) for m in moods}), len(moods))
        self.assertTrue(all("标准普通话" in voice.direction(m) for m in moods))
        for unknown in (None, "", "随意文字"):
            self.assertEqual(voice.direction(unknown), voice.direction("自然"))

    def test_tempo(self):
        self.assertEqual(voice.select_tempo(4.6,1,120),1)
        self.assertAlmostEqual(voice.select_tempo(5.52,1,120),5.52/4.92)
        self.assertEqual(voice.select_tempo(8,1,120),1)
        self.assertEqual(voice.select_tempo(1,1.2,120),1.2)

    def test_busy_and_unknown_are_conservative(self):
        for queue in [{}, {"queue_running": [1], "queue_pending": []},
                      {"queue_running": [], "queue_pending": [1]}]:
            with patch.object(voice, "comfy", return_value=queue) as client:
                self.assertFalse(voice.prepare(Mock(), False))
                client.assert_called_once_with("/queue")

    @patch("qwen_voice.time.sleep")
    def test_idle_before_unload(self, sleep):
        gpu = Mock()
        gpu.mem_get_info.side_effect = [(1024, 1), (8 * 1024**3, 1)]
        with patch.object(voice, "idle", return_value=True), patch.object(voice, "comfy") as client:
            self.assertTrue(voice.prepare(gpu, False))
            client.assert_called_once_with("/free", {"unload_models": True, "free_memory": True})

    @patch("qwen_voice.time.sleep")
    def test_arrival(self, sleep):
        gpu = Mock()
        gpu.mem_get_info.return_value = (1024, 1)
        with patch.object(voice, "idle", side_effect=[True, False]), patch.object(voice, "comfy") as client:
            self.assertFalse(voice.prepare(gpu, False))
            client.assert_not_called()

    def test_no_unload_needed(self):
        gpu = Mock()
        gpu.mem_get_info.return_value = (8 * 1024**3, 1)
        with patch.object(voice, "idle", return_value=True), patch.object(voice, "comfy") as client:
            self.assertTrue(voice.prepare(gpu, False))
            self.assertTrue(voice.prepare(gpu, True))
            client.assert_not_called()


if __name__ == "__main__":
    unittest.main()
