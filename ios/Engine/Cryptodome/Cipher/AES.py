import _umt

MODE_CBC = 2
MODE_GCM = 11


class _CBC:
    def __init__(self, key, iv):
        self._key, self._iv = bytes(key), bytes(iv)

    def decrypt(self, data):
        return _umt.aes_cbc_decrypt(self._key, self._iv, bytes(data))


class _GCM:
    def __init__(self, key, nonce):
        self._key, self._nonce = key, nonce

    def decrypt_and_verify(self, data, tag):
        from yt_dlp.aes import aes_gcm_decrypt_and_verify
        return bytes(aes_gcm_decrypt_and_verify(*map(list, (data, self._key, tag, self._nonce))))


def new(key, mode, iv):
    return {MODE_CBC: _CBC, MODE_GCM: _GCM}[mode](key, iv)
