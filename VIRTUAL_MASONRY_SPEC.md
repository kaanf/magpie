# Sanal masonry grid ("tek masa") — tasarım notu

> Durum: **Planlandı, henüz yapılmadı.** Deneme olarak yazılacak; eski grid
> silinmeden yanında tutulacak ve ikisi ölçülerek karşılaştırılacak.

## Neden?

Kütüphane grid'i şu an **sütunlardan** oluşuyor (`GalleryGridView.masonryGrid`):
`HStack` içinde her sütun ayrı bir `LazyVStack`. Sütun sayısı değişince (zoom /
pinch / Columns ayarı) bir resim başka bir sütuna düşüyor ve SwiftUI bunu
"eski sütundan silindi, yeni sütuna eklendi" diye görüyor. Kart **yeniden
yaratılıyor**.

Bu, eskiden zoom sırasında bir **blink**'e yol açıyordu. Geçici olarak şöyle çözüldü
(toolbar yeniden tasarımıyla aynı commit'te):

- Kartlara `.matchedGeometryEffect(id: asset.id, in: gridNamespace)` eklendi.
  Böylece yeniden yaratılan kart eski yerinden yeni yerine kayıyor.
- `CachedImageView` yeniden yaratıldığında hafızadaki **herhangi bir** boyuttaki
  resmi (daha küçük olsa bile) animasyonsuz ve anında gösteriyor. Daha net olanı
  arka planda `loadUpgrade` ile yüklüyor.

Bu çalışıyor ve kaydırma performansını etkilemiyor (ScrollBench'te ölçüldü, fark
ölçüm dalgalanması içinde). Ama kartlar hâlâ yeniden yaratılıyor. Referans
uygulamada (kullanıcının ekran kaydı) kartlar **hiç yeniden yaratılmıyor**, sadece
yer değiştiriyor.

## Fikir

Grid'i tek bir "masa" olarak kendimiz yazacağız:

1. **Yerleşimi önceden hesapla.** Her asset için `CGRect` (x, y, genişlik,
   yükseklik), en kısa sütuna yerleştirme mantığıyla. Mevcut
   `GalleryDerivedCache.masonry(...)` zaten dağıtımı yapıyor; ona y-ofsetleri ve
   toplam yükseklik eklenir. Sonuç memoize edilir: sadece asset listesi, sütun
   sayısı ya da genişlik değişince yeniden hesaplanır.
2. **Sadece görüneni çiz (sanallaştırma).** `ScrollView` içinde toplam yükseklikte
   tek bir içerik. Görünür alan + yukarıda ve aşağıda yaklaşık 1 ekran yedek ile
   kesişen kartlar bir `ZStack` içinde `.position(...)` ile çizilir.
   `ForEach(visible, id: \.id)`.
3. **Kimlik korunur.** Sütun sayısı değişince sadece kartların `CGRect`'i değişir.
   Aynı `id` ile aynı kart kalır ve `withAnimation` ile kendiliğinden kayar.
   `matchedGeometryEffect` artık gerekmez.

### Görünür aralığı takip etmek

- Kaydırma ofseti `onScrollGeometryChange` ile okunur (zaten
  `ScrollTopFade`'de kullanılıyor).
- **Her pikselde güncelleme yapılmaz.** Görünür pencere parçalara bölünür
  (örneğin 400 pt). State sadece parça değişince güncellenir. Yoksa body her
  karede yeniden hesaplanır ve kaydırma yavaşlar.
- Görünür kartları bulmak için kartlar y'ye göre sıralı tutulur ve ikili arama
  yapılır (her sütun kendi içinde zaten y'ye göre sıralı).

## Korunması gerekenler (mevcut davranış)

Hepsi `GalleryGridView.swift` içinde:

- Üstteki koleksiyon satırı (`collectionStackRow`): sadece "All" seçiliyken,
  filtre ve arama yokken görünür. Masanın üstünde ayrı bir başlık olarak kalabilir.
- Tek sağ tık yakalayıcı (`.onRightClick` + `hoveredCard`): kart başına AppKit
  view **eklenmemeli**. Bu, eskiden kaydırmada %30 ana thread maliyeti çıkarmıştı.
- `AssetCardView` `.equatable()` olarak kalmalı. Kapanışlar (closure)
  karşılaştırmaya girmez.
- `thumbnailMaxSize(colWidth:aspectRatio:)` ile kova (bucket) bazlı tamamen
  önbellekli küçük resimler. `CachedImageView`'in `loadedPath` mantığına
  dokunulmamalı.
- Kart ekleme ve silme geçişleri (opacity + scale).
- `scrollTopFade()`, `debugInitialScroll()` (DEBUG).
- Pinch ile sütun değişimi (`pinchToResize`, `simultaneousGesture`).
- Koleksiyon detayında da aynı grid kullanılıyor (`collectionDetailView` →
  `masonryGrid(..., showsCollectionRow: false)`).
- Detay ekranı açıkken grid altta kalıyor. Açma ve kapama animasyonu
  `ContentView`'de.

## Uygulama planı

1. `VirtualMasonryLayout` (saf hesap: `[AssetItem]`, sütun, genişlik, boşluk →
   `[UUID: CGRect]`, toplam yükseklik), `GalleryDerivedCache` içinde memoize.
2. `VirtualMasonryGrid` view'ı: ScrollView + parça bazlı görünür aralık + ZStack.
3. Bir özellik bayrağı: `@AppStorage("virtualGrid")` (DEBUG'da ya da gizli ayar).
   `masonryGrid` bayrağa göre eskisini veya yenisini döndürür.
4. Yeni grid'de `matchedGeometryEffect` kullanılmaz.
5. Ölçüm (aşağıda). Yeni grid kazanırsa varsayılan yapılır, eski kod bir sürüm
   sonra silinir.

## Ölçüm (karar bununla verilecek)

`Magpie/ScrollBench.swift`, `-D SCROLLBENCH` ile derlenir. Pencereyi 1400×900'e
getirir, sentetik trackpad kaydırması yapar (1 ısınma + 3 ölçüm turu) ve
`BENCH RESULT ...` satırı basar.

```
xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Release \
  -destination 'platform=macOS' -derivedDataPath <tmp>/bench_dd \
  'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) SCROLLBENCH' build
<tmp>/bench_dd/Build/Products/Release/Magpie.app/Contents/MacOS/Magpie | grep "BENCH RESULT"
```

Her varyant en az 2 kez, sırayla dönüşümlü çalıştırılır.

Mevcut grid'in referans sonuçları (60 Hz ekran, 2026-12-25):

| Varyant | avgFPS | lateFrames | worst | hitchTime |
|---|---|---|---|---|
| matchedGeometry yok | 59.8 / 59.9 | 10 / 6 | 45.1 / 33.3 ms | 2.5 / 1.4 ms/s |
| matchedGeometry var (şu anki) | 59.9 / 59.9 | 8 / 8 | 36.1 / 33.3 ms | 1.9 / 1.9 ms/s |

Ayrıca ölçülecek: **sütun değişimi anı**. DEBUG hook'u
`--args -debugOpenMenu columns` 4→2→5→3 sütun değiştirir. Ekran kaydı:
`screencapture -V 7 -R<pencere>`. Kare kare bakılır: boş kart ya da spinner
olmamalı, kartlar kaymalı.

Büyük kütüphane testi: en az 2.000 asset'lik bir kütüphanede de ölçülmeli. Mevcut
`LazyVStack`'in asıl avantajı orada görünür.

## Kabul kriterleri

- Kaydırmada ScrollBench sonuçları mevcut grid'den kötü değil (aynı dalgalanma
  aralığında ya da daha iyi).
- Zoom, pinch ve sütun değişiminde hiçbir kart yeniden yaratılmıyor ve boş
  görünmüyor. Kartlar yeni yerlerine kayıyor.
- Yukarıdaki "korunması gerekenler" listesinin tamamı çalışıyor.
- 2.000+ asset'te açılış ve kaydırma akıcı.

## Yedek plan

SwiftUI sanallaştırması kaydırmada geride kalırsa alternatif: `NSCollectionView`
+ özel masonry `NSCollectionViewLayout`, `NSViewRepresentable` ile sarılır. Hücre
yeniden kullanımı ve kimlik korumayı AppKit yapar. Ama kart içeriği (`AssetCardView`)
için `NSHostingView` hücreleri gerekir, bu yüzden daha büyük bir iş.
