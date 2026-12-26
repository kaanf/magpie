# Detay ekranı performansı — ölçüm notları (26.12.2026)

Branch: `aqua-design-system`. Bu çalışmanın değişiklikleri **henüz commit edilmedi**.

## Şikâyet

Detay (asset viewer) ekranında şu durumlarda kasma var:
- sağa/sola geçerken yeni görsel gelince,
- inspector açılıp kapanırken,
- detaya girerken ve çıkarken.

## Nasıl ölçüldü

- **Benchmark:** `DetailBench.swift` (yalnızca DEBUG). Başlatma: `Magpie -debugOpenMenu detailBench`.
  - 3 sn bekler. Sonra 2 tur çalışır: detayı aç → 6× ileri → 3× geri → inspector'ı gizle → ileri (inspector kapalıyken) → inspector'ı göster → detayı kapat.
  - Bir kare beklenen sürenin 1,5 katından uzun sürerse `CADisplayLink` onu "gecikmiş" sayar.
  - Sonuç konsola ve `~/Library/Logs/Magpie/detail.log` dosyasına yazılır. Açılış ve kapanışta her gecikmiş karenin zamanı da yazılır.
  - Her adım bir `os_signpost` aralığıdır: `com.manath.magpie`, Points of Interest kategorisi, adı "DetailBench".
- **Optimize edilmiş debug derlemesi** (gerçek hıza yakın ölçmek için):
  ```
  xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Debug \
    -destination 'platform=macOS' -derivedDataPath <scratch>/ddo \
    SWIFT_OPTIMIZATION_LEVEL=-O GCC_OPTIMIZATION_LEVEL=s build
  ```
- **Instruments:** `--launch` "ambiguous" hatası verir, çünkü `/Applications/Magpie.app` da var. Uygulamayı binary'den başlat, sonra PID'ye bağlan:
  ```
  xcrun xctrace record --template 'Time Profiler' --attach <PID> --time-limit 34s --output x.trace
  xcrun xctrace record --template 'Animation Hitches' --instrument os_signpost --attach <PID> ...
  ```
  Dışa aktarma: `xctrace export --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'`. `hitches` ve `os-signpost` tabloları da aynı yöntemle çıkar. Analizi Python ile yaptım; signpost aralığına göre aşama aşama topladım.
  - ⚠️ Oturumun sonunda xctrace takıldı (kayıt bitmedi, export boş geldi). Gerekirse `pkill -9 -f xctrace` ile temizle.

## Sonuçlar

Sayı, bir adımdaki gecikmiş karelerin toplam süresi (ms). Az olması iyi.

| Adım | Önce | Sonra |
|---|---|---|
| Detayı aç | 357–431 | ~25 |
| İleri/geri | 117–267 (en kötü kare 70–228) | ~35 (tek gecikmiş kare, en kötü ~55–65) |
| Inspector'ı göster | 162–200 | ~8–17 |
| Inspector'ı gizle | ~17 | ~35–55 |
| İleri (inspector kapalı) | ~33 | ~30–40 |
| Detayı kapat | 389–450 | ~150–200 |

## Bulunan sebepler → yapılan düzeltmeler

1. **SwiftUI büyük `Image`'ı her animasyon karesinde işlemcide yeniden çiziyordu.** Profilde `CGDrawingLayer` → `CGContextDrawImage` / `argb32_image_mark` olarak göründü.
   → Yeni dosya `ViewerLayers.swift`, `ViewerImageLayer` (NSViewRepresentable).
   - Resim `CALayer.contents` olarak veriliyor. Zoom ve kaydırma layer `transform`'u ile yapılıyor.
   - Resim değişince 0,18 sn'lik `CATransition` fade var.
   - Açılışta CA ile 0.94→1 büyüme animasyonu var.
2. **Canlı `.blur(radius: 60)` arka plan her karede yeniden hesaplanıyordu.**
   → `ViewerBackdrop`: tamburnail 64 px'e küçültülüyor, CoreImage ile bir kez blur ve saturation uygulanıyor, sonuç LRU önbellekte tutuluyor (48 adet). Ekrana `ViewerBackdropLayer` (CALayer) basıyor.
   - Görünüm eskisiyle aynı. Sahibinin kararı: blur'lu arka plan **kaldırılmayacak**.
   - Aynısı kütüphane penceresinin `LibraryAmbientBackground` arka planına da uygulandı (`Style.library`).
3. **Inspector'daki `.thickMaterial` arka plan blur'u her karede hesaplanıyordu.**
   → Yerine yarı saydam düz renk kondu: `adaptive(light: white 0.965 @0.84, dark: white 0.115 @0.80)`.
4. **Inspector her açılışta sıfırdan kuruluyordu** (~150 ms tek karede).
   → Artık hep yerinde duruyor. Gizliyken `frame(width: 0).clipped()`, `allowsHitTesting(false)` ve `accessibilityHidden` uygulanıyor.
5. **Gezinme `withAnimation` ile yapılıyordu; inspector'ın tüm içeriği interpolasyona giriyordu.**
   → Ok tuşu, filmstrip ve bench gezinmeleri artık animasyonsuz.
6. **Açılış/kapanıştaki `.scale(0.93)+opacity` geçişi tüm viewer'ı her karede yeniden render ediyordu.**
   → Geçiş sadece `.opacity`. Animasyon artık `ContentView`'daki pencere geneli `.animation`'da değil, `GalleryGridView`'da viewer'ın kendi ZStack'inde. Böylece kütüphaneyi animasyona sokmuyor.
7. **NSTextField/NSTextView, her sayfada CPU'da glif çizimi yapıyordu** (`CABackingStoreUpdate` → `CGContextDelegateDrawGlyphs`).
   → `InlineEditableText` (`InspectorView.swift`): normalde `Text` gösteriyor, tıklayınca TextField'a dönüyor. Enter'a basınca veya odak gidince kapanıyor.
   - Başlık, Source ve Note alanları bunu kullanıyor.
   - Prompt alanı da tıklanana kadar `Text`, tıklanınca `TextEditor`.
8. Ek olarak, `ImageCache` tam boy resimleri 4096 px'e kadar ana thread dışında ekrana hazır BGRA'ya çeviriyor (`wrap(maxConvert: 4096)`).

9. **Inspector açılırken ortadaki resim "tık tık" ilerliyordu.** SwiftUI, inspector kayarken resmin çerçevesini her karede ana thread'den bir adım büyütüp küçültüyordu; resim her adıma yeniden oturuyordu (ana thread bir kare geciktiğinde sıçrama). Üstüne, animasyonun başında CA'nın kendi 0,32 sn'lik animasyonu da bu adımlarla çakışıyordu.
   → `ViewerImageLayer`'a `fitWidth` (inspector kayması bitince resmin sığacağı son genişlik) veriliyor. Resim bu son hedefe tek bir Core Animation yayıyla (`CASpringAnimation`, `uiMotion` ile aynı: response 0.34, damping 0.9) gidiyor; aradaki SwiftUI boyut adımları yok sayılıyor. Yay ekranda görünen konumdan başladığı için yarıda tersine çevirmek de pürüzsüz.

10. **Inspector açılırken tüm ekran ~0,4 sn 30 fps'e düşüyordu.** Animation Hitches: kare çizimi (render) ~19 ms. İçeriksiz inspector akıcıydı; ScrollView'u kaldırmak fark etmedi. Sebep Aqua kontrolleri: her birinde gradyanlar + blur + gölgeler var ve panel kayarken pencere sunucusu bunların hepsini her karede yeniden çiziyordu.
   → `flattened(margin:)` (`ContentView.swift`, `drawingGroup` + gölge payı): `AquaGel`, `AquaSecondary`, `AquaPressed`, `AquaFieldBezel`, `AquaBead` bir kez tek bitmap'e çiziliyor. Ölçüm (`-debugOpenMenu inspectorBench`, 8 aç/kapa): açılış 188 → 15 ms takılma, kapanış 58 → 17 ms, kare çizimi ~19 → ~6 ms. Görsel aynı (ekran görüntüsüyle kontrol). Text field / AppKit view'ların etrafında kullanma.
   - ⚠️ xctrace ham kayıtları `$(getconf DARWIN_USER_TEMP_DIR)/instruments*.ktrace` altında birikiyor (her biri 5–10 GB; bir keresinde disk doldu). Ölçümden sonra sil.

## Kalanlar ve yorumlar

- **Detaydan çıkış hâlâ en kötü adım** (~150–200 ms).
  - Kapanıştan sonraki ~0,35 sn boyunca kareler 33 ms aralıkla geliyor (30 fps).
  - O sırada ana thread neredeyse boşta, yani maliyet render/GPU tarafında.
  - Viewer'ı geçişsiz anında kaldırınca (`removal: .identity`) takılma sürdü, hatta biraz arttı. Sebep viewer'ın fade'i değil; viewer kalkınca **arkadaki kütüphane ekranında** bir şey oluyor.
  - Bakılacak adaylar:
    - `CardLayerCanvas`: `selectedID`/`pinchEnabled` değişimi; `setSelected` örtük CA animasyonu (actions kapalı değil).
    - Görünür kartlar için tamburnail yeniden yükleme. Tam boy resim önbelleği şişirip tamburnailları düşürmüş olabilir.
    - `ScrollEdgeFade` maskesi.
    - Library toolbar/dock'un yeniden compositing'i.
  - Önerilen yöntem: `Animation Hitches` + `hitches-renders`/`hitches-gpu` tablolarına yalnız kapanış aşamasında bakmak.
- **İleri/geri** hâlâ adım başına ~1 gecikmiş kare (~35 ms). Kaynak, inspector'ın SwiftUI güncellemesi (AttributeGraph) ve Aqua kontrollerin `.shadow`'ları (`ShapeLayerShadowHelper`, örneklerin ~%3–4'ü).
  - Fikir: detay toolbar'ındaki Aqua kontrollerde gölgeyi kaldırmak ya da ucuzlatmak.
  - Fikir: inspector içeriğini asset id'ye göre daha dar parçalara bölmek.
- **Instruments ile uygulama içi sayaç uyuşmuyor.** Animation Hitches, ileri/geri adımlarında render tarafında adım başına ~9 kısa (16,7 ms) takılma raporladı; `CADisplayLink` ise ~1 gecikmiş kare görüyor.
  - Fade'i kapatmak (`CATransition`) display-link ölçümünde fark yaratmadı, bu yüzden fade kaldı.
  - Instruments ile karşılaştırma xctrace takıldığı için tamamlanamadı.
- `minificationFilter` `.trilinear` kaldı (kalite). `.linear` ölçülebilir fark yaratmadı.
- Görsel kontrol yapılmadı (kullanıcının ekranını çalmamak için).
  - Açık ve koyu temada şunlara bakılmalı: inspector tonu, arka plan, resim gölgesi.
  - Ayrıca `InlineEditableText`'in tek tıkla düzenleme davranışı denenmeli.
- `CLAUDE.md`'nin Detail View bölümü bu değişikliklere göre güncellendi: ton, ViewerLayers, DetailBench.

## Sıradaki iş (kullanıcı istedi)

**Collections sayfasındaki dialogun açılıp kapanmasındaki yavaşlığı ölçmek.** Muhtemelen "New collection" diyaloğu (`NewCollectionSheet`, `.aquaSheet` — `AquaSheet.swift`). Hangi dialog olduğu kullanıcıyla teyit edilmeli.

Aynı yöntem kullanılabilir: DEBUG'da dialogu otomatik açıp kapatan bir bench (`-debugOpenMenu` + `CADisplayLink`), ardından Time Profiler ve Animation Hitches.

## Değişen dosyalar

- `Magpie/AssetDetailView.swift`
- `Magpie/ViewerLayers.swift` (yeni)
- `Magpie/DetailBench.swift` (yeni, DEBUG)
- `Magpie/InspectorView.swift`
- `Magpie/GalleryGridView.swift`
- `Magpie/ContentView.swift`
- `Magpie/ImageCache.swift`
- `CLAUDE.md`

Release build (test için): `xcodebuild ... -configuration Release -derivedDataPath <scratch>/rel build`
