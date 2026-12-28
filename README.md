# UMTDownloader

<img src="fastlane/metadata/android/en-US/images/icon.png" width="128" alt="UMTDownloader">

UMTDownloader, [Seal](https://github.com/JunkFood02/Seal) tabanlı bağımsız bir Android medya indirme uygulamasıdır. Yalnızca indirme izniniz olan içeriklerde kullanın. iPhone ve iPad sürümü [`ios/`](ios/README.md) klasöründedir.

[APK sürümleri](https://github.com/umutlab/UMTDownloader/releases) · [iPhone sürümü (IPA)](https://github.com/umutlab/UMTDownloader/releases/tag/ios-v1.0.0) · [Sorun bildir](https://github.com/umutlab/UMTDownloader/issues)

Android 7.0 ve üzeri için paket kimliği `io.github.umutlab.umtdownloader`. İlk kararlı sürüm [v1.0.0](https://github.com/umutlab/UMTDownloader/releases/tag/v1.0.0).

**Alfadan geçiş** — 2.0.0-alpha.5 kullanıyorsanız v1.0.0 APK dosyasını sürümler sayfasından indirip mevcut uygulamanın üzerine kurun. Uygulamayı kaldırmayın. Eski güncelleyici sürüm adlarını karşılaştırdığı için bu geçişi otomatik önermez. Android için sayısal sürüm kodu artırıldı.

## Derleme

JDK 21 ve Android SDK 34/35 ile proje kökünde çalıştırın.

```sh
./gradlew :app:testGenericDebugUnitTest :app:assembleGenericRelease -PnoSplits '-PABI_FILTERS=arm64-v8a;armeabi-v7a;x86;x86_64'
```

İmzasız çıktı `app/build/outputs/apk/generic/release/` altında oluşur. İmza anahtarlarını depoya eklemeyin.

## Lisans ve katkılar

[GPLv3](LICENSE). Özgün uygulama JunkFood02 ve Seal katkıcılarına aittir. Bu çatallama uygulama kimliğini, görselleri, güncelleme kaynağını ve gizlilik ayarlarını değiştirir. Önceki proje belgeleri ve katkı listesi için [özgün README](https://github.com/JunkFood02/Seal/blob/5a4f5fb9/README.md) dosyasına bakın.
