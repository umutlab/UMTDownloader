"""Runs the embedded engine on a desktop. Needs ffmpeg, Node.js and Vendor/packages (fetch-deps.sh)."""

import functools
import hashlib
import http.server
import io
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
import unittest.mock
import zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / 'Engine'), str(ROOT / 'Tests')]
import fake_umt  # noqa: E402

sys.modules['_umt'] = fake_umt
import umt_engine  # noqa: E402

PREFERENCES = {
    'audioOnly': False, 'videoFormat': 'compatible', 'resolution': 'best', 'av1Hardware': False,
    'customAudioPreset': False, 'audioFormat': '', 'audioQuality': '', 'convertAudio': '',
    'formatId': '', 'mergeAudioStreams': False, 'formatSorting': False, 'sortingFields': '',
    'subtitles': False, 'embedSubtitles': False, 'keepSubtitles': False, 'autoSubtitles': False,
    'translatedSubtitles': False, 'subtitleLanguages': 'en.*,.*-orig', 'subtitleFormat': '',
    'mergeMkv': False, 'embedThumbnail': False, 'saveThumbnail': False, 'embedMetadata': True,
    'cropArtwork': False, 'splitChapters': False, 'clips': [], 'newTitle': '', 'sponsorBlock': '',
    'cookiesFile': '', 'userAgent': '', 'proxy': '', 'forceIpv4': False, 'restrictFilenames': False,
    'archiveFile': '', 'rateLimit': 0, 'concurrentFragments': 4, 'extractorSubdirectory': False,
    'playlistSubdirectory': False, 'outputTemplate': '%(title).200B [%(id)s].%(ext)s',
}


def prefs(**changes):
    assert not changes.keys() - PREFERENCES.keys()
    return {**PREFERENCES, **changes}


class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *args):
        pass


class EngineTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.root = tempfile.TemporaryDirectory(ignore_cleanup_errors=True)
        cls.media = pathlib.Path(cls.root.name, 'media')
        cls.media.mkdir()
        make = functools.partial(subprocess.run, check=True, cwd=cls.media, capture_output=True)
        source = ['ffmpeg', '-f', 'lavfi', '-i', 'testsrc=d=4:s=160x120:r=10',
                  '-f', 'lavfi', '-i', 'sine=d=4', '-c:v', 'libx264', '-g', '10', '-c:a', 'aac']
        make([*source, 'clip.mp4'])
        (cls.media / 'key').write_bytes(bytes(range(16)))
        (cls.media / 'keyinfo').write_text('key\nkey\n')
        make([*source, '-hls_time', '1', '-hls_list_size', '0', '-hls_key_info_file', 'keyinfo', 'live.m3u8'])
        cls.server = http.server.ThreadingHTTPServer(
            ('127.0.0.1', 0), functools.partial(QuietHandler, directory=cls.media))
        threading.Thread(target=cls.server.serve_forever, daemon=True).start()
        cls.base = f'http://127.0.0.1:{cls.server.server_port}'
        cls.version = umt_engine.start(str(ROOT / 'Vendor/packages'), os.path.join(cls.root.name, 'updates'))

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.root.cleanup()

    def setUp(self):
        fake_umt.events.clear()
        fake_umt.tool_calls.clear()
        fake_umt.cancelled_jobs.clear()
        self.home = tempfile.mkdtemp(dir=self.root.name)

    def run_job(self, action, path='clip.mp4', job='job', **request):
        return json.loads(umt_engine.run(json.dumps({
            'job': job, 'action': action, 'url': f'{self.base}/{path}', 'home': self.home,
            'temp': os.path.join(self.home, 'tmp'), 'preferences': prefs(), **request})))

    def probe(self, path):
        out = subprocess.run(['ffprobe', '-v', 'error', '-show_streams', '-show_format', '-of', 'json', path],
                             capture_output=True, check=True).stdout
        return json.loads(out)

    def one_file(self, response):
        self.assertNotIn('error', response, response.get('log'))
        self.assertEqual(len(response['result']['files']), 1, response)
        return response['result']['files'][0]

    def test_info(self):
        info = self.run_job('info')['result']
        self.assertEqual(info['title'], 'clip')
        self.assertTrue(info['formats'])

    def test_video_download(self):
        path = self.one_file(self.run_job('download'))
        self.assertEqual({s['codec_name'] for s in self.probe(path)['streams']}, {'h264', 'aac'})

    def test_encrypted_hls_download(self):
        path = self.one_file(self.run_job('download', 'live.m3u8'))
        self.assertEqual({s['codec_name'] for s in self.probe(path)['streams']}, {'h264', 'aac'})
        self.assertAlmostEqual(float(self.probe(path)['format']['duration']), 4, delta=.5)
        self.assertTrue(any('fraction' in event for _, event in fake_umt.events))

    def test_audio_conversion(self):
        path = self.one_file(self.run_job('download', preferences=prefs(audioOnly=True, convertAudio='mp3')))
        self.assertTrue(path.endswith('.mp3'))
        self.assertEqual(self.probe(path)['streams'][0]['codec_name'], 'mp3')

    def test_clip_and_title(self):
        path = self.one_file(self.run_job(
            'download', preferences=prefs(clips=[{'start': 1, 'end': 3}], newTitle=r'A \1 title')))
        self.assertIn('[1-3]', path)
        self.assertLess(float(self.probe(path)['format']['duration']), 3.5)
        self.assertIn('1 title', os.path.basename(path))

    def test_archive_reports_repeat(self):
        options = prefs(archiveFile=os.path.join(self.home, 'archive.txt'))
        self.one_file(self.run_job('download', preferences=options))
        self.assertIn('archive', self.run_job('download', preferences=options)['error'])

    def test_command_template(self):
        self.one_file(self.run_job('command', template='-S "ext" # comment'))
        self.assertIn('error', self.run_job('command', template='--no-such-option'))
        self.assertIn('error', self.run_job('command', template='https://example.com'))

    def test_command_without_files_is_an_error(self):
        self.assertIn('error', self.run_job('command', template='--match-filters "duration>9999"'))
        self.assertNotIn('error', self.run_job('command', template='--skip-download'))
        options = prefs(archiveFile=os.path.join(self.home, 'archive.txt'))
        self.one_file(self.run_job('command', template='', preferences=options))
        self.assertIn('archive', self.run_job('command', template='', preferences=options)['error'])

    def test_ffmpeg_uses_the_proxy(self):
        clip = {'clips': [{'start': 1, 'end': 2}]}
        env = {'http_proxy': 'http://127.0.0.1:1'}
        argv = ['ffmpeg', '-i', f'{self.base}/clip.mp4', '-f', 'null', '-']
        proc = umt_engine.NativePopen(argv, env=env)
        self.assertNotEqual(proc.wait(), 0)
        self.assertEqual(umt_engine.NativePopen(argv).wait(), 0)
        with self.assertRaises(ValueError):
            umt_engine.NativePopen(argv, env={'http_proxy': 'socks5://127.0.0.1:1'}).wait()
        self.assertIn('error', self.run_job('download', preferences=prefs(proxy='http://127.0.0.1:1', **clip)))

    def test_chapters_are_reported(self):
        info = {'id': 'x', 'title': 'v', 'ext': 'mp4', 'url': f'{self.base}/clip.mp4', 'chapters': [
            {'start_time': 0, 'end_time': 2, 'title': 'a'}, {'start_time': 2, 'end_time': 4, 'title': 'b'}]}
        from yt_dlp.extractor.generic import GenericIE
        with unittest.mock.patch.object(GenericIE, '_real_extract', lambda *_: info):
            result = self.run_job('download', preferences=prefs(splitChapters=True))
        names = sorted(os.path.basename(path) for path in result['result']['files'])
        self.assertEqual(names, ['1 - a.mp4', '2 - b.mp4', 'v.mp4'])

    def test_artwork_is_cropped(self):
        square = umt_engine.build_download_args(
            prefs(audioOnly=True, convertAudio='mp3', cropArtwork=True), 'home', 'temp')
        options = umt_engine.yt_dlp.parse_options(square).ydl_opts['postprocessor_args']
        output = os.path.join(self.home, 'cover.mp3')
        subprocess.run([
            'ffmpeg', '-f', 'lavfi', '-i', 'sine=d=1', '-f', 'lavfi', '-i', 'testsrc=d=1:s=320x180', '-map', '0', '-map',
            '1', '-frames:v', '1', *options['embedthumbnail+ffmpeg_o'], output], check=True, capture_output=True)
        cover = next(s for s in self.probe(output)['streams'] if s['codec_type'] == 'video')
        self.assertEqual((cover['width'], cover['height']), (180, 180))

    def test_template_cannot_spawn_processes(self):
        response = self.run_job('command', template='--exec "touch pwned"')
        self.assertFalse(os.path.exists('pwned'))
        self.assertFalse(fake_umt.tool_calls, response)

    def test_cancel(self):
        fake_umt.cancelled_jobs.add('job')
        self.assertTrue(self.run_job('download')['cancelled'])

    def test_cancel_during_ffmpeg(self):
        original = fake_umt.run_tool

        def cancel_midway(job, tool, argv):
            fake_umt.cancelled_jobs.add(job)
            return 255, ''

        fake_umt.run_tool = cancel_midway
        try:
            response = self.run_job('download', preferences=prefs(audioOnly=True, convertAudio='mp3'))
        finally:
            fake_umt.run_tool = original
        self.assertTrue(response.get('cancelled'), response)

    def test_update(self):
        def release(version, requires=()):
            data = io.BytesIO()
            with zipfile.ZipFile(data, 'w') as archive:
                archive.writestr('yt_dlp/version.py', f"__version__ = '{version}'")
            digest = hashlib.sha256(data.getvalue()).hexdigest()
            return data.getvalue(), {
                'info': {'version': version, 'requires_dist': list(requires)},
                'urls': [{'filename': 'x-py3-none-any.whl', 'digests': {'sha256': digest},
                          'url': 'https://files.pythonhosted.org/x.whl'}]}

        def update(wheel, info):
            fetch = lambda url: wheel if url.endswith('.whl') else json.dumps(info).encode()  # noqa: E731
            with unittest.mock.patch.object(umt_engine, '_fetch', fetch):
                return self.run_job('update')

        target = pathlib.Path(umt_engine._updates_dir, '9999.1.1')
        self.assertFalse(update(*release(self.version))['result']['installed'])
        wheel, info = release('9999.1.1')
        self.assertIn('Checksum', update(wheel + b'x', info)['error'])
        self.assertEqual(os.listdir(umt_engine._updates_dir), [])
        self.assertTrue(update(wheel, info)['result']['installed'])
        self.assertTrue((target / 'yt_dlp/version.py').exists())
        shutil.rmtree(target)

    def test_rejects_other_schemes_and_paths(self):
        for url in ('file:///etc/passwd', '--exec=ls', 'ytsearch:cats', ''):
            self.assertIn('http', self.run_job('info', url=url)['error'])
        for template in ('/tmp/x', '../x', 'a/../../x', ''):
            with self.assertRaises(ValueError):
                umt_engine.build_download_args(prefs(outputTemplate=template), 'home', 'temp')

    def test_errors_are_readable(self):
        response = self.run_job('info', 'missing.mp4')
        self.assertIn('404', response['error'])
        self.assertNotIn('ERROR:', response['error'])

    def test_parallel_jobs(self):
        results = {}
        threads = [threading.Thread(target=lambda n=n: results.update({n: self.run_job(
            'download', job=f'job{n}', temp=os.path.join(self.home, f'tmp{n}'),
            preferences=prefs(outputTemplate=f'{n}.%(ext)s'))})) for n in range(3)]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join()
        self.assertEqual(len({self.one_file(result) for result in results.values()}), 3)

    def test_every_option_is_accepted_by_yt_dlp(self):
        everything = prefs(
            formatId='1+2', mergeAudioStreams=True, subtitles=True, embedSubtitles=True, keepSubtitles=True,
            autoSubtitles=True, subtitleFormat='srt', mergeMkv=True, embedThumbnail=True, saveThumbnail=True,
            cropArtwork=True, splitChapters=True, sponsorBlock='default', cookiesFile='cookies.txt',
            userAgent='UA', proxy='http://127.0.0.1:1', forceIpv4=True, restrictFilenames=True,
            archiveFile='archive', rateLimit=100, extractorSubdirectory=True, playlistSubdirectory=True)
        for audio in (False, True):
            args = umt_engine.build_download_args(
                {**everything, 'audioOnly': audio}, 'home', 'temp', playlist_index=2, extractor='../You/Tube')
            umt_engine.yt_dlp.parse_options(['--ignore-config', *args])
            self.assertNotIn('..' + os.sep, args[args.index('-P') + 1])

    def test_js_solver_runs(self):
        from yt_dlp.extractor.youtube.jsc._registry import _jsc_providers
        provider = _jsc_providers.value['WebKit']
        code = provider._construct_stdin(
            type('P', (), {'_lib_script': type('S', (), {'code': 'var lib = {};'}),
                           '_core_script': type('S', (), {'code': 'var jsc = {default: d => d.requests};'})}),
            'player', False, [])
        self.assertEqual(json.loads(provider._run_js_runtime(provider, code)), [])

    def test_broken_update_falls_back_to_bundled(self):
        updates = pathlib.Path(self.home, 'updates')
        (updates / '9999.1.1/yt_dlp').mkdir(parents=True)
        (updates / '9999.1.1/yt_dlp/__init__.py').write_text('raise ImportError("broken")')
        (updates / 'staging-x').mkdir()
        (updates / 'staging-x.whl').write_text('')
        script = (f'import sys; sys.path[:0] = {[str(ROOT / "Engine"), str(ROOT / "Tests")]!r}; import fake_umt; sys.modules["_umt"] = fake_umt;'
                  f'import umt_engine; print(umt_engine.start({str(ROOT / "Vendor/packages")!r}, {str(updates)!r}))')
        done = subprocess.run([sys.executable, '-c', script], capture_output=True, text=True)
        self.assertEqual(done.stdout.strip(), self.version, done.stderr)
        self.assertEqual(os.listdir(updates), [])


if __name__ == '__main__':
    unittest.main()
