# UMTDownloader iOS

UMTDownloader'ın iPhone ve iPad sürümü (iOS 17 ve üzeri). Arayüz SwiftUI ile yazılmıştır; indirmeleri Android sürümündeki gibi gerçek [yt-dlp](https://github.com/yt-dlp/yt-dlp) yapar.

## Kurulum

App Store'da yoktur; imzasız IPA'yı kendi Apple hesabınızla imzalayıp kurarsınız.

1. [Actions](https://github.com/umutlab/UMTDownloader/actions/workflows/ios.yml) sayfasında son başarılı çalışmayı açın, `UMTDownloader-ios-unsigned` dosyasını indirip zip'ten çıkarın (GitHub'da oturum açmanız gerekir).
2. IPA'yı [AltStore](https://altstore.io) veya [Sideloadly](https://sideloadly.io) ile kurun.
3. iPhone'da **Ayarlar › Gizlilik ve Güvenlik › Geliştirici Modu**'nu açın.

Ücretsiz Apple hesabıyla imzalanan uygulamalar 7 günde bir yenilenmelidir.

## Android sürümünden farklar

- aria2c, SD kart, tema seçenekleri, ayar yedekleme ve paylaşım menüsü eklentisi yoktur. Bağlantıyı yapıştırın ya da **UMTDownloader ile indir** kestirmesini kullanın.
- Arayüz Türkçe ve İngilizcedir.
- iOS uygulamaları arka planda sınırlar. iOS 26'da indirmeler arka planda sürebilir; eski sürümlerde uygulamayı açık tutun. Yarım kalan indirme kaldığı yerden sürdürülebilir.

## Derleme

macOS, Xcode 26, Python 3.14 ve Homebrew gerekir. ffmpeg kaynaktan derlendiği için ilk derleme uzun sürer.

```sh
brew install xcodegen autoconf automake libtool pkg-config nasm gnu-sed
Scripts/fetch-deps.sh
Scripts/build-ffmpeg.sh
xcodegen generate
open UMTDownloader.xcodeproj
```

Motor testleri herhangi bir bilgisayarda çalışır (ffmpeg ve Node gerekir): `python3.14 Tests/test_engine.py`

## Lisanslar

Uygulama [GPLv3](../LICENSE) lisanslıdır. Birlikte dağıtılan bileşenler: [CPython](https://github.com/beeware/Python-Apple-support) (PSF), yt-dlp (Unlicense), [ffmpeg-kit-next](https://github.com/arthenica/ffmpeg-kit-next) ve FFmpeg (LGPLv3), LAME (LGPL), OpenSSL (Apache 2.0), mutagen (GPLv2+), certifi (MPL 2.0), requests (Apache 2.0), urllib3 ve charset-normalizer (MIT), idna ve websockets (BSD).
