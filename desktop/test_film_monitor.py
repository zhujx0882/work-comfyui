from film_monitor import snapshot
from pathlib import Path
from tempfile import TemporaryDirectory
import json, unittest

class FilmMonitorTests(unittest.TestCase):
    def test_receipt_is_not_a_download(self):
        with TemporaryDirectory() as temp:
            film=Path(temp)
            (film/'镜头清单.json').write_text(json.dumps(dict(shots=[1,2],characters=['a'],seconds=10,height=720)))
            log=film/'recovery.log'
            log.write_text('2026-01-01 00:00:00 +0000 任务中止 sensitive\n2026-01-01 00:01:00 +0000 核对优云绑定\n2026-01-01 00:02:00 +0000 已提交 board2\n')
            boards=film/'分镜图'
            boards.mkdir()
            (boards/'01.png').write_bytes(b'x'*30)
            (boards/'02.ready.json').touch()
            def report(alive=True):
                return snapshot(film,film,alive,('运行中',1767225730),1767225735)
            self.assertEqual(report()['boards'],1)
            self.assertNotIn('sensitive',str(report()))
            (film/'board2.output').touch()
            self.assertIn('正在下载',report()['phase'])
            self.assertEqual(report()['boards'],1)
            self.assertTrue(report(False)['warn'])
            self.assertEqual(report(False)['checked'],0)
            with log.open('a') as f:f.write('2026-01-01 00:03:00 +0000 关机待核对 sensitive\n')
            self.assertTrue(report()['warn'])
            self.assertNotIn('sensitive',str(report()))
