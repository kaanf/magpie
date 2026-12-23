# Magpie — devir notu (2026-12-23)

Yeni sohbette ilk iş bu dosyayı oku.

## Proje
- Magpie = Manather'in yeniden adlandırılmış kopyası (`~/Projects/magpie`, branch `main`). Orijinal Manather `~/Projects/manathr/Manather`'da, dokunulmuyor.
- SwiftUI + SwiftData, macOS 26.5, Xcode 27. Kendi verisi: `~/Library/Application Support/Magpie/Magpie.store` ve `~/Library/Application Support/MagpieAssets`.
- Amaç: mevcut tasarımı silmeden Cape'deki "Magpie" projesine göre iyileştirmek. Referans: Cape → Magpie → "App screens" sayfası (8 HTML mockup: 01 Library, 01b Library dark, 02 Asset detail, 02c Toolbar options, 03 Collections, 04 Boards, 05 Board canvas, 07 Settings – AI Providers). İkon "App icon" sayfasında (uygulandı).

## Kullanıcı kararları
- Asset detail: **Cape "02 · Asset detail" çizimi aynen** (A seçeneği iptal, 02c kullanılmaz). Üst satır kütüphane araç çubuğuyla aynı yerde; görselin iki yanında yuvarlak cam ←/→ düğmeleri; alt kapsül yok. (Yapıldı: üst satır, yan düğmeler, sahne boşlukları, görsel köşe+gölge.)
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
2. ⏸ **Şimdilik kapalı (kullanıcı kararı 2026-12-23):** Kütüphane yalnızca görsel/GIF/video ve web sitesi gösterir. Snippet/Skill/MCP `AppFeatures.textAssets = false` (AssetItem.swift) ile gizli: galeri, board paneli, + menüsü, yapıştır/dosya içe aktarma, "Import from ~/.claude", MCP `add_snippet/add_skill/add_mcp_server`. Veri silinmez. Kartlar yine de hazır (`TextAssetCards.swift`). **Library kartları**: Skill kartı (ikon, başlık, açıklama, SKILL rozeti, SKILL.md), MCP kartı (koyu komut alanı + MCP rozeti, ad, stdio), Snippet kartı (koyu kod + altta dil rozeti, başlık, "Snippet").
3. ✅ **Collections ve Boards sayfaları** (CollectionFolderCard.swift: PageHeader, CollectionFolderCard, BoardCard + BoardMiniCanvas, NewItemCard). Arama ad/başlığa göre filtreler; sağ tıklanan kartta mavi halka; menüde arka plan karartılmıyor (eski karar).
4. ✅ **Asset detail** (commit bekliyor): düzen + inspector çizime göre (koyu cam panel 368 pt / 26 pt köşe, 196 pt önizleme, mavi cam "Generate variation" / "Visit site", kapsül alanlar, Copy + yenile; yenile artık `AIClient.describePrompt` ile AI'ya prompt yazdırır, eskiden sadece kopyalıyordu).
5. ✅ **Board canvas**: üst satır kütüphane araç çubuğu hizasında (ortada başlık + "Edited … · N items", sağda Library + mavi "Export PNG"), ok aracı rayda frame'in altında, frame etiketi çerçevenin üstünde gri. Ray vurgu rengi mavi kaldı (tasarımdaki teal değil). DEBUG: `-debugOpenMenu board`.
6. ✅ **Settings** (Cape 07, 07a–d, 23 Ara güncellemesi): her zaman koyu cam modal 900×600 r28, hap şeklinde sekmeler, altta ikon + sürüm. MCP Server ayrı sekme değil, CLI Agents'ın üstünde kart. Yeni gerçek ayarlar: tema System/Light/Dark (`themeMode`), grid yoğunluğu (`gridColumns`, artık kalıcı), açılışta başlat (SMAppService), kütüphane depolama dökümü + Show in Finder, AI özellik anahtarları (`ai.feature.*`; Inspector/ExportGoalSheet okur). Tasarımda olup eklenmeyenler (kullanıcı kararı): menü çubuğu ikonu, "Open saves in", otomatik güncelleme/beta, "Add existing folder", ajanlara tek tıkla Connect. DEBUG: `-debugOpenMenu settings -debugSettingsTab general|libraries|providers|cli|about`.

Açık küçük işler: Cape ikon sayfasının başlığı hâlâ "Manather · app icon". `.github` iş akışları ve `CLAUDE.md` henüz var olmayan `Manath-iq/Magpie` reposunu gösteriyor.

## Derleme ve doğrulama
Performansı **Release** derlemesiyle değerlendir (`-configuration Release`); kurulu `/Applications/manather.app` da Release. Debug derlemesi SwiftUI kaydırma/hover'da belirgin kasar.

```sh
xcodebuild -project Magpie.xcodeproj -scheme Magpie -configuration Debug \
  -derivedDataPath /tmp/magpie-dd CODE_SIGNING_ALLOWED=NO build
open /tmp/magpie-dd/Build/Products/Debug/Magpie.app --args -ApplePersistenceIgnoreState YES
```
Test verisi: `--args -mcpEnabled YES` ile yerel MCP sunucusu (4319, token `defaults read com.manath.magpie mcpToken`) açılır; `add_skill` / `add_mcp_server` / `add_snippet` ile örnek eklenebilir.

DEBUG başlatma parametreleri (ekran görüntüsü için): `-debugWindowWidth 900`, `-debugFullScreen YES`, `-debugOpenMenu asset|collection|collections|boards|board|settings|add|library|detail`, `-debugScrollY 300`, `-debugOpenSubmenu "s:Add to collection"`, `-isDarkMode YES/NO`.

Pencere görüntüsü: en büyük Magpie penceresinin id'sini `CGWindowListCopyWindowInfo` ile bul (Swift betiği), sonra `screencapture -x -o -l <id> out.png`. Kırpma: `sips -c H W --cropOffset 1 1` (0 0 kullanma).
