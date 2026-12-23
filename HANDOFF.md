# Magpie — devir notu (2026-12-23)

Yeni sohbette ilk iş bu dosyayı oku.

## Proje
- Magpie = Manather'in yeniden adlandırılmış kopyası (`~/Projects/magpie`, branch `main`). Orijinal Manather `~/Projects/manathr/Manather`'da, dokunulmuyor.
- SwiftUI + SwiftData, macOS 26.5, Xcode 27. Kendi verisi: `~/Library/Application Support/Magpie/Magpie.store` ve `~/Library/Application Support/MagpieAssets`.
- Amaç: mevcut tasarımı silmeden Cape'deki "Magpie" projesine göre iyileştirmek. Referans: Cape → Magpie → "App screens" sayfası (8 HTML mockup: 01 Library, 01b Library dark, 02 Asset detail, 02c Toolbar options, 03 Collections, 04 Boards, 05 Board canvas, 07 Settings – AI Providers). İkon "App icon" sayfasında (uygulandı).

## Kullanıcı kararları
- Asset detail araç çubuğu: **seçenek A** — altta ortada yüzen cam kapsül, 2 sn sonra kendiliğinden gizlenir.
- Board canvas: ok aracı sadece soldaki araç rayına taşınır, bağlayıcı (connector) yok.
- Ayarlar'daki **MCP Server sekmesi kalıyor** (Cape'de çizilmemiş, o kadar).
- Sağ tık menüleri Cape stilinde (yapıldı).
- Üst araç çubuğu **Manather'deki gibi**: trafik ışıklarının altında, Manather'in "My Library ⇅" görünümü (arka kapsül yok), Manather'in "Search..." alanı hep açık. Sekmeler **her zaman ortada**; arama sığmazsa gizlenir, sekmeler asla kaymaz.
- Minimum pencere 720 × 480.

## Yapılanlar (commit'li)
- Yeni ad, ikon, kendi SwiftData deposu.
- Mavi vurgu rengi (rgb 59,130,246), `toolbarPill`, cam "+" düğmesi, küçültülmüş araç çubuğu ve filtre satırı.
- `CustomContextMenu.swift`: `MagpieMenu` (koyu, kompakt, 26 pt satırlar), `MenuAnchorLayout` (fare imlecinin sağ altında açılır, kenarda döner), `FlyoutLayout` (alt menüler), `onRightClick(in:)`. Varlık, koleksiyon ve board kartlarında kullanılıyor. Menü arka planı karartmıyor.
- Koleksiyon/board sağ tık: Open, Rename, Export for… (koleksiyon), Duplicate, Delete.
- Araç çubuğu satırı: `ViewThatFits` + `CenteredToolbarRow` Layout (GalleryGridView.swift sonu). **Ölçülen genişlikleri @State'e yazma** — açılışta AppKit drag-region hesabı sırasında çökmeye yol açtı (c08effd).
- `WindowChrome` (ContentView.swift): tam ekran durumunu izler; tam ekranda üst boşluk daha az.

## Sıradaki adımlar (plan)
2. **Library kartları**: Skill kartı (ikon, başlık, açıklama, SKILL rozeti, SKILL.md), MCP kartı (koyu komut alanı + MCP rozeti, ad, stdio), Snippet kartı (koyu kod + altta dil rozeti, başlık, "Snippet").
3. **Collections ve Boards sayfaları**: başlıklar ("Collections" / "6 collections · 48 saves" + New collection; "Boards" / "Moodboards for your next build" + New board), büyük kartlar, tür rozetleri, board'lar 3 sütun "N items · Edited …" + ⋯ düğmesi, sonda "New" kartları, arama bu sayfalarda da filtrelesin, sağ tıklanan kartta mavi halka.
4. **Asset detail**: seçenek A araç çubuğu (gezinme, yakınlaştırma, eylemler, inspector), mavi "Generate variation", kapsül girişler, Copy yanında yenile düğmesi, "to navigate" ipucunu kaldır.
5. **Board canvas**: alt başlık "Edited … · N items", sağ üstte Library düğmesi ve mavi "Export PNG", ok aracı sol raya, frame etiketleri.
6. **Settings**: 4×2 sağlayıcı kutuları, tek detay kartı, durumda gecikme süresi, AI özellik kartları, kısa adlar "Gemini" ve "xAI". MCP Server sekmesi kalır.

Açık küçük işler: Cape ikon sayfasının başlığı hâlâ "Manather · app icon". `.github` iş akışları ve `CLAUDE.md` henüz var olmayan `Manath-iq/Magpie` reposunu gösteriyor.

## Derleme ve doğrulama
```sh
xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Debug \
  -derivedDataPath /tmp/magpie-dd CODE_SIGNING_ALLOWED=NO build
open /tmp/magpie-dd/Build/Products/Debug/Magpie.app --args -ApplePersistenceIgnoreState YES
```
DEBUG başlatma parametreleri (ekran görüntüsü için): `-debugWindowWidth 900`, `-debugFullScreen YES`, `-debugOpenMenu asset|collection|add|library`, `-debugOpenSubmenu "s:Add to collection"`, `-isDarkMode YES/NO`.

Pencere görüntüsü: en büyük Magpie penceresinin id'sini `CGWindowListCopyWindowInfo` ile bul (Swift betiği), sonra `screencapture -x -o -l <id> out.png`. Kırpma: `sips -c H W --cropOffset 1 1` (0 0 kullanma).
