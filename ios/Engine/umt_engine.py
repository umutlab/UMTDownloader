"""yt-dlp running inside the app process.

iOS forbids child processes, so everything yt-dlp would normally spawn is routed to native code
through the built-in `_umt` module (see UMTPython.m).
"""

import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import urllib.request
import zipfile

import _umt

BASENAME = '%(title).200B'
OUTPUT_DEFAULT = BASENAME + '.%(ext)s'
OUTPUT_CLIPS = BASENAME + ' [%(section_start)d-%(section_end)d].%(ext)s'
OUTPUT_CHAPTERS = f'chapter:{BASENAME}/%(section_number)d - %(section_title).200B.%(ext)s'
CROP_ARTWORK = '''+ffmpeg_o:-c:v mjpeg -vf crop="'if(gt(ih,iw),iw,ih)':'if(gt(iw,ih),ih,iw)'"'''
RESOLUTIONS = ('2160', '1440', '1080', '720', '480', '360')
SUBTITLE_FORMATS = ('ass', 'lrc', 'srt', 'vtt')
PROGRESS_INTERVAL = 0.25
LOG_LINES = 400

_current = threading.local()
_updates_dir = None
yt_dlp = None


# MARK: argument building (ported from the Android app's DownloadUtil.kt)

def _audio_sorter(p):
    if not p['customAudioPreset']:
        return []
    return [
        *{'m4a': ['acodec:aac'], 'opus': ['acodec:opus']}.get(p['audioFormat'], []),
        *{'high': ['abr~192'], 'medium': ['abr~128'], 'low': ['abr~64']}.get(p['audioQuality'], []),
    ]


def _video_sorter(p):
    resolution = p['resolution']
    res = [f'res:{resolution}'] if resolution in RESOLUTIONS else ['+res'] if resolution == 'lowest' else []
    if p['videoFormat'] == 'compatible':
        return ['proto', 'vcodec:h264', 'ext', *res]
    return [*res, 'vcodec:av01' if p['av1Hardware'] else 'vcodec:vp9.2']


def _sort_args(p, fields):
    if p['formatSorting'] and p['sortingFields']:
        return ['-S', p['sortingFields']]
    return ['-S', ','.join(fields)] if fields else []


def _network_args(p):
    args = []
    if p['cookiesFile']:
        args += ['--cookies', p['cookiesFile']]
        if p['userAgent']:
            args += ['--add-header', f'User-Agent:{p["userAgent"]}']
    if p['proxy']:
        args += ['--proxy', p['proxy']]
    if p['forceIpv4']:
        args += ['-4']
    if p['restrictFilenames']:
        args += ['--restrict-filenames']
    return args


def _subtitle_args(p, *, embed):
    if not p['subtitles']:
        return []
    args = []
    if p['autoSubtitles']:
        args += ['--write-auto-subs']
        if not p['translatedSubtitles']:
            args += ['--extractor-args', 'youtube:skip=translated_subs']
    if p['subtitleLanguages']:
        args += ['--sub-langs', p['subtitleLanguages']]
    if embed and p['embedSubtitles']:
        args += ['--embed-subs']
        if p['keepSubtitles']:
            args += ['--write-subs']
    else:
        args += ['--write-subs']
    if p['subtitleFormat'] in SUBTITLE_FORMATS:
        args += ['--convert-subs', p['subtitleFormat']]
    return args


def _format_args(p):
    args = ['-f', p['formatId']]
    return [*args, '--audio-multistreams'] if p['mergeAudioStreams'] else args


def _video_args(p):
    args = ['--embed-metadata', '--no-embed-info-json']
    args += _format_args(p) if p['formatId'] else _sort_args(p, _video_sorter(p) + _audio_sorter(p))
    args += _subtitle_args(p, embed=True)
    if p['mergeMkv'] or (p['subtitles'] and p['embedSubtitles']):
        args += ['--remux-video', 'mkv', '--merge-output-format', 'mkv']
    if p['embedThumbnail']:
        args += ['--embed-thumbnail']
    if p['clips']:
        args += ['--no-embed-chapters']
    return args


def _audio_args(p, *, playlist):
    args = ['-x', *_subtitle_args(p, embed=False)]
    if p['formatId']:
        args += _format_args(p)
    elif p['convertAudio'] in ('mp3', 'm4a'):
        args += ['--audio-format', p['convertAudio']]
    else:
        args += _sort_args(p, _audio_sorter(p))
    if p['embedMetadata']:
        args += ['--embed-metadata', '--embed-thumbnail', '--convert-thumbnails', 'jpg']
        if p['cropArtwork']:
            # A JPEG needs no conversion, so MP3 artwork is also cropped while it is embedded.
            args += ['--ppa', 'ThumbnailsConvertor' + CROP_ARTWORK, '--ppa', 'EmbedThumbnail' + CROP_ARTWORK]
    args += ['--parse-metadata', '%(release_year,upload_date)s:%(meta_date)s']
    if playlist:
        args += [
            '--parse-metadata', '%(album,playlist,title)s:%(meta_album)s',
            '--parse-metadata', '%(track_number,playlist_index)d:%(meta_track)s',
        ]
    else:
        args += ['--parse-metadata', '%(album,title)s:%(meta_album)s']
    return args


def _check_template(template):
    # yt-dlp sanitizes field values but trusts the template itself.
    if not template or template.startswith('/') or '..' in template.split('/'):
        raise ValueError(f'Invalid output template: {template!r}')
    return template


def build_info_args(p, playlist_index=None):
    args = [*_network_args(p), '-R', '1', '--socket-timeout', '10', '--no-playlist']
    if p['audioOnly']:
        args += ['-x']
    args += _sort_args(p, _video_sorter(p) + _audio_sorter(p))
    if p['autoSubtitles']:
        args += ['--write-auto-subs']
        if not p['translatedSubtitles']:
            args += ['--extractor-args', 'youtube:skip=translated_subs']
    if playlist_index:
        args += ['--yes-playlist', '--playlist-items', str(playlist_index)]
    return args


def build_download_args(p, home, temp, *, playlist_index=None, extractor=''):
    args = ['--no-mtime', *_network_args(p)]
    if p['archiveFile']:
        args += ['--download-archive', p['archiveFile']]
    if p['rateLimit']:
        args += ['-r', f'{int(p["rateLimit"])}K']
    if playlist_index:
        args += ['--yes-playlist', '--playlist-items', str(playlist_index)]
    else:
        args += ['--no-playlist']
    if p['concurrentFragments'] > 1:
        args += ['--concurrent-fragments', str(int(p['concurrentFragments']))]

    args += _audio_args(p, playlist=bool(playlist_index)) if p['audioOnly'] else _video_args(p)
    if p['sponsorBlock']:
        args += ['--sponsorblock-remove', p['sponsorBlock']]
    if p['saveThumbnail']:
        args += ['--write-thumbnail', '--convert-thumbnails', 'jpg']
    if p['extractorSubdirectory'] and extractor:
        home = os.path.join(home, re.sub(r'[^\w.-]', '_', extractor))
    args += ['-P', home, '-P', f'temp:{temp}']
    for clip in p['clips']:
        args += ['--download-sections', f'*{int(clip["start"])}-{int(clip["end"])}']
    if p['newTitle']:
        # The replacement is a re.sub template, so backslashes must stay literal.
        args += ['--replace-in-metadata', 'title', '^.+$', p['newTitle'].replace('\\', r'\\')]

    if p['splitChapters']:
        args += ['--split-chapters', '-o', OUTPUT_CHAPTERS]
        output = f'{BASENAME}/{OUTPUT_DEFAULT}'
    elif p['clips']:
        output = OUTPUT_CLIPS
    else:
        output = _check_template(p['outputTemplate'])
    if playlist_index and p['playlistSubdirectory']:
        output = f'%(playlist|Playlist)s/{output}'
    return [*args, '-o', output]


# MARK: child process replacement

class NativePopen:
    """The part of subprocess.Popen yt-dlp uses, backed by the in-process ffmpeg."""

    def __init__(self, args, *_, text=False, stdout=None, stderr=None, shell=False, env=None, **kwargs):
        tool = '' if shell or isinstance(args, str) else os.path.basename(args[0])
        if tool not in ('ffmpeg', 'ffprobe'):
            raise FileNotFoundError(f'{tool or args!r} cannot run on iOS')
        self.args = args
        self.returncode = None
        self.stdin = self.stdout = self.stderr = None
        self._tool = tool
        self._text = bool(text or kwargs.get('encoding') or kwargs.get('universal_newlines'))
        self._pipes = stdout, stderr
        # yt-dlp hands the proxy over in the environment, which an in-process ffmpeg does not have.
        self._proxy = (env or {}).get('http_proxy')
        self._output = None

    def _run(self):
        if self._output is not None:
            return
        argv, report = _network_inputs(self.args[1:], self._proxy), None
        if self._tool == 'ffprobe' and any(arg.startswith('-show_') for arg in argv):
            # Keeps the report apart from ffprobe's log output.
            fd, report = tempfile.mkstemp(prefix='ffprobe-')
            os.close(fd)
            argv = ['-o', report, *argv]
        job = getattr(_current, 'job', '')
        try:
            self.returncode, log = _umt.run_tool(job, self._tool, argv)
            if report:
                with open(report, encoding='utf-8', errors='replace') as file:
                    self._output = file.read(), log
            else:
                self._output = '', log
        finally:
            if report:
                os.unlink(report)
        _raise_if_cancelled(job)

    def communicate(self, input=None, timeout=None):
        if input:
            raise OSError('ffmpeg cannot read from a pipe on iOS')
        self._run()
        out, err = self._output
        stdout, stderr = self._pipes
        if stderr == subprocess.STDOUT:
            out, err = out + err, ''
        if not self._text:
            out, err = out.encode(), err.encode()
        return (out if stdout == subprocess.PIPE else None,
                err if stderr == subprocess.PIPE else None)

    communicate_or_kill = communicate

    def wait(self, timeout=None):
        self._run()
        return self.returncode

    def poll(self):
        return self.returncode

    def kill(self, **kwargs):
        pass  # A native session is only ever stopped by cancelling its job.

    terminate = kill

    def __enter__(self):
        return self

    def __exit__(self, *_):
        return False

    @classmethod
    def run(cls, *args, timeout=None, input=None, **kwargs):
        proc = cls(*args, **kwargs)
        out, err = proc.communicate(input)
        default = '' if proc._text else b''
        return out or default, err or default, proc.returncode


def _network_inputs(argv, proxy):
    """Adds the proxy and certificate checks to every address ffmpeg is given."""
    result = []
    for index, arg in enumerate(argv):
        address = argv[index + 1] if arg == '-i' and index + 1 < len(argv) else ''
        if address.startswith(('http://', 'https://')):
            if proxy:
                if not proxy.startswith('http://'):
                    raise ValueError('This download needs ffmpeg, which only supports http:// proxies')
                result += ['-http_proxy', proxy]
            if address.startswith('https://'):
                result += ['-tls_verify', '1']
        result.append(arg)
    return result


# MARK: YouTube JavaScript challenges

def _register_js_solver():
    from yt_dlp.extractor.youtube.jsc._builtin.ejs import EJSBaseJCP
    from yt_dlp.extractor.youtube.jsc.provider import (
        JsChallengeProviderError,
        register_preference,
        register_provider,
    )
    from yt_dlp.extractor.youtube.pot._provider import BuiltinIEContentProvider

    @register_provider
    class WebKitJCP(EJSBaseJCP, BuiltinIEContentProvider):
        PROVIDER_NAME = 'webkit'
        JS_RUNTIME_NAME = 'webkit'

        def is_available(self):
            return self._available

        def _run_js_runtime(self, stdin):
            try:
                return _umt.solve_js(stdin)
            except RuntimeError as error:
                raise JsChallengeProviderError(f'WebKit: {error}') from error

    @register_preference(WebKitJCP)
    def _preference(provider, requests):
        return 1000


# MARK: startup

def _load(path=None):
    global yt_dlp
    if path:
        sys.path.insert(0, path)
    try:
        import yt_dlp as module
        import yt_dlp.downloader.external
        import yt_dlp.postprocessor.embedthumbnail
        import yt_dlp.postprocessor.ffmpeg
        import yt_dlp.utils._utils
        import yt_dlp.YoutubeDL  # noqa: F401
        for name, loaded in list(sys.modules.items()):
            if name.startswith('yt_dlp') and isinstance(vars(loaded).get('Popen'), type):
                loaded.Popen = NativePopen
        # The bundled build is known, so skip yt-dlp's version probing.
        pp = module.postprocessor.ffmpeg.FFmpegPostProcessor
        pp._version_cache = {None: None, 'ffmpeg': '9.0', 'ffprobe': '9.0'}
        pp._features_cache = {'ffmpeg': {'fdk': False, 'setts': True, 'needs_adtstoasc': False}}
        _register_js_solver()
        yt_dlp = module
    except BaseException:
        if path:
            sys.path.remove(path)
        for name in [n for n in sys.modules if n.partition('.')[0] in ('yt_dlp', 'yt_dlp_ejs')]:
            del sys.modules[name]
        raise


def _version_key(version):
    return tuple(int(part) for part in re.findall(r'\d+', version))


def start(packages, updates_dir):
    """Loads the newest usable yt-dlp: a downloaded update, or the copy shipped with the app."""
    global _updates_dir
    _updates_dir = updates_dir
    # 512 KiB, the iOS default for secondary threads, is too small for yt-dlp's fragment workers.
    threading.stack_size(4 * 1024 * 1024)
    sys.path.insert(0, packages)
    import certifi
    # ffmpeg's CA bundle, which also covers what it opens on its own: redirects, HLS segments and keys.
    os.environ['SSL_CERT_FILE'] = certifi.where()

    with open(os.path.join(packages, 'yt_dlp', 'version.py'), encoding='utf-8') as file:
        bundled = re.search(r"__version__ = '([^']+)'", file.read()).group(1)
    # Everything but the newest version goes, including what an interrupted update left behind.
    installed = sorted(
        os.listdir(updates_dir) if os.path.isdir(updates_dir) else (),
        key=lambda name: _version_key(name) if re.fullmatch(r'[\d.]+', name) else (), reverse=True)
    for index, name in enumerate(installed):
        path = os.path.join(updates_dir, name)
        if index == 0 and _version_key(name) > _version_key(bundled):
            try:
                _load(path)
                continue
            except Exception:
                traceback.print_exc()
        if os.path.isdir(path):
            shutil.rmtree(path, ignore_errors=True)
        else:
            os.unlink(path)
    if not yt_dlp:
        _load()
    return yt_dlp.version.__version__


# MARK: jobs

class _Logger:
    def __init__(self, job):
        self.job = job
        self.lines = []
        self.last_error = ''

    def _add(self, line):
        _raise_if_cancelled(self.job)
        self.lines.append(line)
        del self.lines[:-LOG_LINES]

    debug = info = warning = _add

    def error(self, line):
        self.last_error = line
        self._add(line)


def _raise_if_cancelled(job):
    if job and _umt.cancelled(job):
        raise yt_dlp.utils.DownloadCancelled('Cancelled')


def _progress_hook(job):
    last = 0

    def hook(status):
        nonlocal last
        _raise_if_cancelled(job)
        now = time.monotonic()
        if status['status'] != 'downloading' or now - last < PROGRESS_INTERVAL:
            return
        last = now
        total = status.get('total_bytes') or status.get('total_bytes_estimate')
        done = status.get('downloaded_bytes') or 0
        count = status.get('fragment_count')
        fraction = done / total if total else (status.get('fragment_index') or 0) / count if count else None
        _emit(job, fraction=min(fraction, 1) if fraction is not None else None,
              downloaded=int(done), total=int(total) if total else None,
              speed=status.get('speed'), eta=status.get('eta'))

    return hook


def _postprocessor_hook(job):
    def hook(status):
        _raise_if_cancelled(job)
        if status['status'] == 'started':
            _emit(job, processing=True)

    return hook


def _emit(job, **event):
    _umt.event(job, json.dumps(event))


def _options(args, job, logger):
    try:
        parsed = yt_dlp.parse_options(['--ignore-config', '--no-cache-dir', *args])
    except SystemExit as error:
        raise ValueError('Invalid yt-dlp options') from error
    return parsed, {
        **parsed.ydl_opts,
        'logger': logger,
        'color': {'stdout': 'no_color', 'stderr': 'no_color'},
        'progress_hooks': [_progress_hook(job)],
        'postprocessor_hooks': [_postprocessor_hook(job)],
    }


_INFO_KEYS = (
    'id', 'title', 'uploader', 'channel', 'uploader_id', 'duration', 'thumbnail', 'webpage_url',
    'original_url', 'extractor', 'extractor_key', 'vcodec', 'ext', 'filesize', 'filesize_approx')
_FORMAT_KEYS = (
    'format_id', 'format_note', 'ext', 'vcodec', 'acodec', 'width', 'height', 'fps', 'tbr',
    'filesize', 'filesize_approx')


def _pick(source, keys):
    return {key: source[key] for key in keys if source.get(key) is not None}


def _best_thumbnail(info):
    return info.get('thumbnail') or next(
        (t['url'] for t in reversed(info.get('thumbnails') or ()) if t.get('url')), None)


def _summary(info):
    return {
        **_pick(info, _INFO_KEYS),
        'thumbnail': _best_thumbnail(info),
        'formats': [_pick(f, _FORMAT_KEYS) for f in info.get('formats') or () if f.get('ext') != 'mhtml'],
        'subtitles': sorted(info.get('subtitles') or ()),
    }


def _action_info(request, logger):
    parsed, options = _options(
        build_info_args(request['preferences'], request.get('playlistIndex')), request['job'], logger)
    options.update(ignoreerrors=False, skip_download=True)
    with yt_dlp.YoutubeDL(options) as ydl:
        info = ydl.extract_info(request['url'], download=False)
        info = next((e for e in info.get('entries') or () if e), info)
        if info.get('_type') in ('playlist', 'multi_video'):
            raise ValueError('No downloadable media was found at this address')
        return _summary(info)


def _action_playlist(request, logger):
    args = [*_network_args(request['preferences']), '--flat-playlist', '-R', '1', '--socket-timeout', '10']
    parsed, options = _options(args, request['job'], logger)
    options.update(ignoreerrors=False, skip_download=True)
    with yt_dlp.YoutubeDL(options) as ydl:
        info = ydl.sanitize_info(ydl.extract_info(request['url'], download=False))
    if info.get('_type') != 'playlist':
        return {'title': info.get('title') or '', 'entries': []}
    return {
        'title': info.get('title') or '',
        'entries': [{
            'index': index,
            'title': entry.get('title') or entry.get('url') or str(index),
            'duration': entry.get('duration'),
            'uploader': entry.get('uploader') or entry.get('channel'),
            'thumbnail': _best_thumbnail(entry),
        } for index, entry in enumerate(info.get('entries') or (), 1) if entry],
    }


def _download(url, options, logger, archive):
    files, chapters = [], []

    def collect_chapters(status):
        # Set by SplitChapters and visible from the next step on.
        chapters.extend(c['filepath'] for c in status['info_dict'].get('chapters') or () if c.get('filepath'))

    options.setdefault('post_hooks', []).append(files.append)
    options['postprocessor_hooks'].append(collect_chapters)
    with yt_dlp.YoutubeDL(options) as ydl:
        code = ydl.download([url])
    files = [path for path in dict.fromkeys(files + chapters) if os.path.exists(path)]
    if not files and (code or not options.get('skip_download')):
        raise RuntimeError(logger.last_error or (
            'Already in the download archive' if archive else 'Nothing was downloaded'))
    return {'files': files}


def _action_download(request, logger):
    p = request['preferences']
    parsed, options = _options(build_download_args(
        p, request['home'], request['temp'],
        playlist_index=request.get('playlistIndex'), extractor=request.get('extractor') or '',
    ), request['job'], logger)
    options['ignoreerrors'] = False
    return _download(request['url'], options, logger, p['archiveFile'])


def _action_command(request, logger):
    p = request['preferences']
    archive = ['--download-archive', p['archiveFile']] if p['archiveFile'] else []
    args = ['-P', request['home'], '-P', f'temp:{request["temp"]}', '--no-mtime',
            *_network_args(p), *archive, *shlex.split(request['template'], comments=True)]
    parsed, options = _options(args, request['job'], logger)
    if parsed.urls:
        raise ValueError('A template can only contain options')
    return _download(request['url'], options, logger, p['archiveFile'])


def _fetch(url, limit=64 * 1024 * 1024):
    import certifi
    import ssl
    context = ssl.create_default_context(cafile=certifi.where())
    with urllib.request.urlopen(url, timeout=20, context=context) as response:
        data = response.read(limit + 1)
    if len(data) > limit:
        raise ValueError('Update is unexpectedly large')
    return data


def _install_wheel(package, version, target):
    release = json.loads(_fetch(f'https://pypi.org/pypi/{package}/{version}/json'))
    wheel = next(f for f in release['urls'] if f['filename'].endswith('-py3-none-any.whl'))
    if not wheel['url'].startswith('https://files.pythonhosted.org/'):
        raise ValueError('Unexpected download address')
    data = _fetch(wheel['url'])
    if hashlib.sha256(data).hexdigest() != wheel['digests']['sha256']:
        raise ValueError(f'Checksum mismatch for {package}')
    path = f'{target}.whl'
    try:
        with open(path, 'wb') as file:
            file.write(data)
        with zipfile.ZipFile(path) as archive:
            archive.extractall(target)  # zipfile drops absolute and parent paths
    finally:
        os.unlink(path)


def _action_update(request, logger):
    """Installs the latest yt-dlp from PyPI. It is loaded at the next app launch."""
    info = json.loads(_fetch('https://pypi.org/pypi/yt-dlp/json'))['info']
    version, current = info['version'], yt_dlp.version.__version__
    if not re.fullmatch(r'[\d.]+', version):
        raise ValueError('Unexpected version number')
    target = os.path.join(_updates_dir, version)
    if _version_key(version) <= _version_key(current):
        return {'version': current, 'installed': False}
    if os.path.isdir(target):
        return {'version': version, 'installed': True}

    os.makedirs(_updates_dir, exist_ok=True)
    staging = tempfile.mkdtemp(prefix='staging-', dir=_updates_dir)
    try:
        _install_wheel('yt-dlp', version, staging)
        solver = next((m.group(1) for r in info['requires_dist'] or ()
                       if (m := re.match(r'yt-dlp-ejs==([\d.]+)', r))), None)
        if solver:
            _install_wheel('yt-dlp-ejs', solver, staging)
        import compileall
        compileall.compile_dir(staging, quiet=2)
        os.rename(staging, target)
    finally:
        shutil.rmtree(staging, ignore_errors=True)
    return {'version': version, 'installed': True}


_ACTIONS = {
    'info': _action_info,
    'playlist': _action_playlist,
    'download': _action_download,
    'command': _action_command,
    'update': _action_update,
}


def _clean_message(error):
    message = re.sub(r'\x1b\[[0-9;]*m', '', str(error)).removeprefix('ERROR: ')
    return re.sub(r'; please report this issue on .*', '', message, flags=re.S) or type(error).__name__


def run(payload):
    """Runs one job to completion on the calling thread. Never raises."""
    request = json.loads(payload)
    logger = _Logger(request['job'])
    _current.job = request['job']
    try:
        if 'url' in request and not re.match(r'https?://[^\s/]', request['url'], re.I):
            raise ValueError('Only http and https links are supported')
        result = {'result': _ACTIONS[request['action']](request, logger)}
    except BaseException as error:
        cancelled = _umt.cancelled(request['job'])
        result = {'cancelled': True} if cancelled else {'error': _clean_message(error)}
        if not cancelled and not isinstance(error, yt_dlp.utils.YoutubeDLError):
            logger.lines.append(traceback.format_exc())
    finally:
        _current.job = ''
    result['log'] = '\n'.join(logger.lines)
    return json.dumps(result)
