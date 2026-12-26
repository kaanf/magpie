# Sanal masonry grid ("tek masa") — tasarım notu

> Durum: **İlk sürüm yazıldı (2026-12-25), gizli bayrak arkasında.** Eski grid
> varsayılan olarak duruyor. Yeni grid `Magpie/VirtualMasonryGrid.swift` içinde,
> `--args -virtualGrid YES` ya da `defaults write <bundle id> virtualGrid -bool YES`
> ile açılıyor. Sonuçlar ve kalan işler en altta.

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

### Sütun değişimi animasyonu (araştırmadan sonra eklendi)

Sanallaştırmada yalnızca görünen kartlar çizildiği için iki tuzak var:

1. **Animasyon sırasında eski ve yeni görünenlerin birleşimi çizilmeli.**
   Sadece yeni görünenler çizilirse, ekrana yeni giren kartlar kaymak yerine
   aniden belirir, çıkanlar da kaybolur. Akış iki adımlı:
   - **Adım 1 (animasyonsuz, tek kare):** Eski yerleşim korunur. Yeni yerleşimde
     görünecek ama şu an çizilmeyen kartlar, **eski yerlerinde** (ekran dışında)
     çizime eklenir.
   - **Adım 2 (animasyonlu):** Yeni yerleşime geçilir. Eski görünenler de
     animasyon bitene kadar (~0,35 sn) çizimde tutulur, sonra bırakılır.
   - Yalnızca ekranın kendisine giren ya da çıkan kartlar eklenir, yedek
     ekranlar eklenmez. Yani bu kısa an için ek kart sayısı birkaç düzineyi geçmez.
     Hem öncesinde hem sonrasında ekran dışında kalan kartlar hiç çizilmez.
2. **Kaydırma konumu bir karta göre korunmalı.** Sütun sayısı değişince toplam
   yükseklik de değişir. En üstte görünen kart kimliğiyle hatırlanır, yeni
   yerleşimde aynı kart ekranda aynı yükseklikte kalacak şekilde kaydırma
   konumu düzeltilir. Bu düzeltme kartların kaymasıyla aynı animasyonla yapılır.
   (LazyLayoutKit de kimliğe dayalı sabitleme kullanıyor.)

Pencere genişliği değişince (canlı yeniden boyutlandırma) animasyon yapılmaz,
yeni yerleşim anında uygulanır.

### Kart yükseklikleri önceden bilinmeli

Sanal yerleşim her kartın yüksekliğini kart çizilmeden önce bilmek zorunda.
- Resim, gif, video, link: yükseklik = genişlik ÷ en-boy oranı (zaten biliniyor).
- Yazı kartları (skill, MCP, snippet) şu an içeriklerine göre boy alıyor. Yeni
  grid'de yükseklikleri kart çizilmeden önce yazı ölçümüyle (`NSFont` satır
  yüksekliği + satır kaydırma ölçümü) hesaplanır ve sonuç saklanır. Kart bu
  yükseklikte, içerik üste hizalı çizilir.

### Araştırma özeti (2026-12-25)

- SwiftUI `Layout` protokolü eager çalışıyor: bütün alt view'ları baştan
  yaratıyor. Apple WWDC26'da "sadece eager, Feedback açın" dedi. Bu yüzden
  büyük kütüphane için uygun değil.
- `LazyVStack` yükseklikleri tahmin ediyor ve kaydırdıkça düzeltiyor, gerçek
  masonry için uygun değil.
- Topluluğun çözümü (LazyLayoutKit, macOS 15+, `onScrollGeometryChange` üzerine)
  bu spec'teki fikirle aynı. Ama değişiklikleri animasyonsuz uyguluyor, bu yüzden
  kütüphane olarak değil fikir kaynağı olarak kullanılıyor.
- Proje hedefi macOS 26.5, gerekli API'lerin hepsi mevcut.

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

## İlk sürüm sonuçları (2026-12-25)

Yapılanlar:
- `VirtualMasonryLayout`: saf yerleşim hesabı (en kısa sütun, gerçek yükseklikler,
  sütun başına ikili arama). `GalleryDerivedCache.virtualLayout(...)` içinde
  memoize. Yazı kartlarının yükseklikleri ölçülüp (id, genişlik, içerik) anahtarıyla saklanıyor.
- `VirtualMasonryGrid`: ScrollView + 400 pt'lik parçalarla görünür pencere +
  tek tuval üzerinde `offset` ile kartlar. Kart kimliği asset id'si.
- Sütun değişimi iki adımlı. Animasyon süresince çizilen kart kümesi
  **donduruluyor**: kaydırma penceresi geçici olarak devre dışı kalıyor ve
  ekleme/silme efekti `.identity` oluyor. İlk denemede yedek kartlar animasyonun
  içinde soluklaşarak eklenip yarı saydam "hayalet" görüntü oluşturuyordu; bu
  dondurmayla düzeldi.
- `AssetCardView.slotHeight`: kart verilen yüksekliği dolduruyor, içerik üste hizalı.

Sütun değişimi (`-debugOpenMenu columns`, 30 fps kare kare): 4→2, 2→5, 5→3
geçişlerinin üçünde de boş kart, yükleniyor simgesi ya da yarı saydam kart yok.
Kartlar yeni yerlerine kayıyor.

ScrollBench (Release, 60 Hz, aynı kütüphane, dönüşümlü):

| Varyant | avgFPS | lateFrames | worst | hitchTime |
|---|---|---|---|---|
| Eski grid (sütunlar) | 59.9 / 59.9 | 5 / 7 | 33.3 / 33.3 ms | 1.2 / 1.6 ms/s |
| Yeni grid (sanal) | 59.9 / 59.8 | 6 / 12 | 33.3 / 33.3 ms | 1.4 / 2.8 ms/s |

İkisi dalgalanma aralığında. Yeni grid kötü değil, ama belirgin şekilde daha iyi de değil.

Not: Uygulama doğrudan binary'den başlatılınca pencere açılmıyor. Bench için
binary'yi başlattıktan sonra `open -a <Magpie.app>` ile pencereyi açtır.

### Büyük kütüphane testi (2026-12-25)

Test ortamı (`Magpie/DebugSeed.swift`, sadece DEBUG / SCROLLBENCH):
- `MAGPIE_STORE_DIR=<klasör>` ayrı bir veritabanı kullanır, `MAGPIE_SEED_ASSETS=2000`
  boşsa doldurur. Resimler MagpieAssets'teki mevcut dosyalara sadece referans
  verir, dosyalar kopyalanmaz ya da silinmez. Her 12 karttan biri yazı kartıdır.
- Uygulamanın **ayrı bundle id'li bir kopyası** ile çalıştır (`PlistBuddy` ile
  `CFBundleIdentifier` değiştir, `codesign --force --sign -`, `PlugIns` sil).
  Böylece UserDefaults (aktif kütüphane, sütunlar) gerçek uygulamadan ayrı kalır.
- ⚠️ Test modunda Safari köprüsü, MCP sunucusu ve ekran görüntüsü kısayolu
  **başlatılmaz**. İlk denemede başlıyorlardı ve kullanıcının Safari'den yaptığı
  2 kayıt test veritabanına gitti.

ScrollBench, 2.000 asset (36 farklı resim tekrar ediyor), Release, 60 Hz, dönüşümlü:

| Varyant | avgFPS | missedFrames | worst | hitchTime |
|---|---|---|---|---|
| Eski grid (sütunlar) | 59.7 / 59.7 | 22 / 21 | 76.5 / 94.7 ms | 5.0 / 4.7 ms/s |
| Yeni grid (sanal) | 59.8 / 59.8 | 17 / 17 | 33.9 / 33.3 ms | 4.0 / 4.0 ms/s |

Yeni grid büyük kütüphanede daha iyi. En önemlisi, eski grid'deki 75–95 ms'lik
uzun takılmalar yeni grid'de hiç yok.

Diğer kontroller:
- [x] Genişlik: içerik genişliği artık ScrollView'ın **içinden** ölçülüyor. Fare
      bağlıyken klasik kaydırma çubuğu ~16 pt yer kaplıyor; ilk sürüm bunu
      hesaba katmıyordu ve grid sağdan taşıyordu.
- [x] Yazı kartları (`AppFeatures.textAssets` geçici olarak açılarak test edildi;
      uygulamada şu an kapalı): ölçülen yükseklik gerçek yükseklikten en fazla
      ~3 pt farklı. Kartta `fixedSize(vertical:)` kullanılıyor, böylece birkaç
      pt'lik eksik iki satırlık başlığı tek satıra sıkıştırmıyor.
      Sütun dağılımı eski grid'den biraz farklı. Bunun sebebi yeni grid'in tahmini
      oran yerine gerçek yükseklikleri kullanması; bu beklenen bir fark.
- [x] Canlı pencere boyutlandırma: ilk sürümde sütun sayısı aynı kalsa bile kartlar
      sütunlar arasında zıplıyordu. Sütun seçimi piksel yüksekliklerle yapılıyordu;
      sabit 16 pt boşluk yüzünden "en kısa sütun" genişliğe göre değişiyordu.
      Artık sütun seçimi eski grid'deki gibi genişlikten bağımsız birimlerle
      (1 / oran) yapılıyor, gerçek yükseklikler sadece y konumu için kullanılıyor.
      Dağılım eski grid'le aynı.
- [x] Kaydırılmış konumda sütun değişimi (4→2→5→3): üstteki kartlar ekranda kalıyor.

Kalan işler (varsayılan yapmadan önce):
- [ ] Kart ekleme/silme, çöp kutusu, koleksiyon detayı, sağ tık, pinch: elle kontrol
- [ ] Açılış süresi ölçümü (2.000 asset)
- [ ] Çok sayıda farklı resimli gerçek bir kütüphanede kaydırma (test kütüphanesinde
      36 resim tekrar ettiği için küçük resim önbelleği işi kolaylaştırıyor)

## Pinch zoom, Atlas tarzı (2026-12-25)

Referans: Atlas'ın ekran kaydı (kare kare ölçüldü). Orada zoom kesintisiz, imlecin
altındaki içerik yerinde kalıyor, kartlar yeni yerlerine uçuyor, oturma ~0,3 sn ve
zıplamasız; yeni giren kart önce renkli kutu olarak geliyor.

Sanal grid'de (sadece `virtualGrid` açıkken) yapılanlar:
- **Önce ölçek, bırakınca dizilme (Atlas'taki gibi):** Parmaklar hareket ederken
  dizilim hiç değişmiyor; tuval sadece `scaleEffect` ile pinch noktasından
  büyüyüp küçülüyor (yerleşim hesabı yok, parmağı 1:1 takip). Küçülünce ekrana
  giren ek kartlar da çiziliyor (`pinchVisibleRange`). Parmak kalkınca pinch'lenen
  kart genişliğine en yakın sütun sayısı (log ölçekte) uygulanıyor ve kartlar tek
  hareketle yeni yerlerine kayıyor. Ölçek aynı animasyonda 1'e döndüğü için
  kartlar çizildikleri yerden yola çıkıyor, zıplama yok.
- **Parmak altı sabit:** Bırakınca kaydırma konumu, parmakların altındaki kart
  (ölçek hesaba katılarak, kart içindeki oranıyla) aynı yükseklikte kalacak
  şekilde ayarlanıyor. Yatayda kart yeni sütununa gidiyor (Atlas'ta da öyle).
- **Animasyon:** `VirtualMasonryMotion.settle` = `.spring(duration: 0.32, bounce: 0)`,
  canlı pinch = kısa `interactiveSpring` (yeni animasyonla hız korunarak birleşiyor).
  Uçlarda lastik efekti.
- **Yoğunluk:** 2–12 sütun (sütun en az 80 pt). Boşluk sütun sayısıyla daralıyor:
  ≤4 → 16, 5–6 → 12, 7+ → 8 pt (`VirtualMasonryLayout.spacing(forColumns:)`).
  Eski grid 2–6'da kalıyor.
- **Yer tutucu:** Küçük resim yüklenene kadar resmin baskın rengi (`dominantColorsHex`)
  gösteriliyor, spinner yok (`CachedImageView.placeholderTint`).

Test: `--args -virtualGrid YES -debugPinch YES` (DEBUG ya da SCROLLBENCH) gerçek
pinch kodundan geçen bir senaryo oynatır: uzaklaş, bekle, bırak; sonra yaklaş,
bekle, bırak. `screencapture -V 9 -R<pencere>` ile kaydedilip kare kare bakılır. Ayrı bundle
id'li kopya + `MAGPIE_STORE_DIR` ile çalıştır (yoksa gerçek sütun ayarı değişir).

### FLIP + gölge (2026-12-25, ikinci tur)

Kullanıcı geri bildirimi: çok uzaklaşınca çökme, hareket Atlas kadar akıcı değil,
performans zayıf. Bulgular ve düzeltmeler:
- **Çökme:** trackpad uçta büyütme oranını 0 bildirebiliyor → ölçek 0 → sonsuz →
  `Int(...)` çöküyordu (`index(near:)`). Oran 0,05'e sınırlandı, ek korumalar eklendi.
- **FLIP:** Önceden sütun değişiminde her kartın çerçevesi (boyut + konum) her
  karede animasyonla değişiyor, yani 100+ kart her karede yeniden yerleşiyordu.
  Atlas'ta kartlar son boyutlarında çiziliyor, sadece dönüşümle (transform) kayıyor.
  Artık öyle: kartlar yeni çerçevelerinde bir kez yerleşiyor, `FlipEffect`
  (GeometryEffect) onları ekrandaki eski yerlerine büküyor ve `flipProgress` 0 → 1
  animasyonuyla bırakıyor. Kaydırma konumu da tek karede, animasyonsuz ayarlanıyor
  (ekran o karede aynen önceki gibi görünüyor). Sadece önce ya da sonra ekranda olan
  kartlar harekete katılıyor.
- **Gölge:** Kart başına `.elevation(.low)` gölgesi, büyütülmüş tuvalde her kare
  yeniden çiziliyordu. Gölgeli/gölgesiz ölçüm: yaklaşma pinch'i ort. 52 ms → 16,7 ms.
  Önce sadece hareket sırasında kapatıldı; sonra kullanıcının kararıyla kütüphane
  kartlarında gölge tamamen kaldırıldı (hover dahil). Not: ortam değişkeni
  `.equatable()` kartlara ulaşmıyor, böyle bir bilgi parametreyle geçirilmeli.

Ölçüm (Release, 300 asset, uygulama içi display-link sayacı, `PINCH …` satırları):

| Aşama | Önce | Sonra |
|---|---|---|
| Uzaklaşma pinch'i | 16,7 ms ort. | 16,7 ms ort., en kötü 16,7 |
| Yaklaşma pinch'i | 52 ms ort. (47/48 kare geç) | 16,7 ms ort., en kötü 24–30 |
| Bırakınca dizilme | — | kayma boyunca 16,7 ms |

### Takılan zoom + pencere sürükleme alanı (2026-12-25, üçüncü tur)

- **Zoom takılı kalıyordu** (hızlı art arda pinch sonrası tepki yok; sekme
  değiştirince düzeliyordu). Pinch artık SwiftUI `MagnifyGesture` yerine AppKit
  `NSEvent` magnify olaylarından okunuyor (`MagnifyMonitor`, began/changed/ended/
  cancelled). Galeri `pinchEnabled` ile ızgaranın önde olmadığını bildiriyor
  (görüntüleyici, ayarlar, menüler açıkken). "Bırakılıyor" durumu için bekçi:
  150 ms içinde yeniden dizilme gelmezse her durumda kapanıyor; sütun değişimi
  başka yoldan (genişlik değişimiyle) gelirse de kapanıyor.
- **Yakınlaştırma ~50–67 ms/kare** (gölge kaldırıldıktan sonra da). Profil
  (`sample`): zaman `NSWindow _resetDragMargins` → `_regionForOpaqueDescendants` →
  SwiftUI `platformGlobalWindowDragPreventionPath` → `shape_union` içinde. AppKit
  her karede pencerenin sürüklenebilir alanını, tıklanabilir tüm view'ların
  şekillerini birleştirerek yeniden hesaplıyor; büyüyen tuval başlık çubuğunun
  altına girince ~200 yuvarlak kart birleştiriliyordu. Çözüm: hareket sırasında
  tuvalde `.allowsHitTesting(false)`. Sonuç: yakınlaştırma 16,7 ms/kare.
  (Uzaklaşmanın hep hızlı olması bundandı: küçülen tuval başlık çubuğundan uzaklaşıyor.)

- **Yakınlaşınca kart ekrandan kayboluyordu** (küçük kütüphane). Uzaklaşmış
  ızgara pencereye sığınca kaydırma çubuğu kayboluyor, yakınlaşınca geri gelip
  içeriği ~17 pt daraltıyordu → kod bunu pencere boyutu değişimi sandı, kartı
  parmak altında tutmadı. Çözüm: kaydırma çubuğu tamamen kaldırıldı
  (`.scrollIndicators(.never)`, sahibin kararı). Ayrıca büyüyen ızgara bir kare
  önce boş alanla uzatılıyor (`extentFloor`): kaydırma eski, kısa içeriğe göre
  0'a kırpılmasın. Test: `-debugPinch YES -debugPinchAnchor YES` (`PINCH anchor
  want y=… got y=…`).

- **Ekleme/silme animasyonu.** Aynı sütun ve genişlikte liste değişince
  (çöpe atma, geri yükleme, yeni asset, sıralama) `applyListChange` aynı FLIP'i
  kullanır: kalan kartlar boşluğu kayarak doldurur, yeni kart %94'ten büyüyüp
  belirir, silinen kart hemen kalkar (üstünde toz efekti oynar). 24'ten fazla
  kart değişirse (kategori, arama) animasyonsuz geçer. Reduce Motion açıkken
  animasyon yok. Test: `-debugListChange YES`.

| Aşama (300 asset, Release) | Önce | Sonra |
|---|---|---|
| Uzaklaşma pinch'i | 16,7 ms | 16,7 ms |
| Yaklaşma pinch'i | 52–67 ms | 16,7 ms |
| Bırakınca kayma | — | 16,7 ms (ilk hazırlık karesi hariç) |

Kalan tek uzun kare (~55 ms) bırakma anındaki hazırlık karesi: ekran o karede
değişmiyor, hareket ~0,05 sn geç başlıyor. Bir de uzaklaşmadan sonra, hareket
bittiğinde (dondurma kalkınca çok sayıda kart eklenirken) ~60 ms'lik bir kare var.

Kalan işler:
- [ ] Gerçek trackpad ile elle deneme (senaryo testi jest tanıyıcıyı atlıyor)
- [ ] Alt köşede zoom kapsülü (kaydırıcı + "×1.2" göstergesi)
- [ ] Küçük kartlarda köşe yuvarlaklığı (12 pt yoğun grid'de ağır duruyor) — tasarım kararı

## Durum (2026-12-26)

Sanal ızgara herkes için varsayılan oldu; eski sütun ızgarası (LazyVStack,
`pinchToResize`, `distributeToColumns`) ve `virtualGrid` bayrağı kaldırıldı.
Test bayrakları artık `-virtualGrid` gerektirmez (`-debugPinch YES`,
`-debugListChange YES`).
