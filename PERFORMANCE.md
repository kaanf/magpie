# Magpie: senaryolar ve performans testi (27.12.2026)

Ortam: Apple M4, 60 Hz, optimize edilmiş test derlemesi, 1400×900 pencere, 600 kayıtlık test veritabanı (550'si görünür).
Araçlar: Instruments (Time Profiler), `sample`, uygulama içi kare sayacı.
Kare sayacı ana iş parçacığını izler; yalnızca GPU'da düşen kareleri göstermez.

Tekrar çalıştırmak için (yalnızca DEBUG derlemesi, gerçek kütüphaneye dokunmaz):

    MAGPIE_STORE_DIR=/tmp/magpie-test MAGPIE_SEED_ASSETS=600 \
      <Magpie.app>/Contents/MacOS/Magpie -debugOpenMenu fullBench [-debugBench library|panel|pages|viewer|inspector]

## Senaryolar

✅ otomatik ölçüldü · ◐ yalnızca bir kısmı ölçüldü · ☐ ölçülmedi, elle denenmeli

### Dashboard (Library, Collections, Boards)
- ✅ Kaydırma: ilk geçiş ve önbellek doluyken · ◐ trafik ışığı kapsülünün belirip kaybolması
- ✅ İmleci kartların üzerinde gezdirme (boş daire) · ☐ el imleci, daireye tıklayarak seçme
- ✅ Pinch ile yakınlaştırma ve bırakma, sütun sayısı 2/4/6 · ☐ ⌘+ ⌘− ⌘0 arayüz ölçeği
- ✅ View paneli ve Add menüsü (artının 45° dönmesi) açma/kapama
- ✅ Web link alanı açma/iptal · ✅ koleksiyon adı alanı, emoji paneli · ☐ pano adı alanı, yapıştırma, dosya seçme, ekran görüntüsü alınırken bekleme
- ✅ Arama: aç, harf harf yaz, temizle, kapat · ☐ bulunan koleksiyon/pano kapsülleri, son aramalar
- ✅ Renk filtresi, sıralama, Trash kategorisi · ☐ tür filtresi, Unsorted, kütüphane değiştirme
- ✅ Seçim: tek, ⇧+ok ile genişletme, tümü, temizleme · ☐ ⌘/⇧+tık, Space ile Quick Look, ⌘C
- ✅ Kart sağ tık menüsü · ☐ çoklu seçim menüsü, koleksiyon/pano menüsü, menüde klavye
- ✅ Çöpe atma, geri alma bildirimi, toz efekti · ☐ kalıcı silme onayı, geri yükleme
- ◐ Dosya bırakma perdesi · ☐ kartı dışarı ya da koleksiyona sürükleme, hayalet kart
- ✅ Sekme geçişleri, koleksiyona girme/çıkma (Boards boştu) · ☐ dolu Boards sayfası, pano açma
- ✅ Settings, ⌘K penceresi, tema değişimi · ☐ Settings içi sekmeler, dışa aktarma ve Design language pencereleri
- ☐ Buton basma animasyonu, menü ipuçları, boş ekranlar, Reduce Motion

### Asset detail
- ✅ Karttan açılma ve karta dönme (uçuş) · ☐ ekran dışındaki karta dönme
- ✅ ←/→ tek tek ve basılı tutarak
- ✅ Çift tık yakınlaştırma · ☐ pinch, yakınken sürükleme ve sınıra geri yaylanma
- ✅ Denetçiyi gösterme/gizleme, denetçi açıkken gezinme, koleksiyon menüsü
- ☐ Palet rengi kopyalama, başlık/etiket/not/kaynak düzenleme, prompt düzenleme ve kopyalama
- ☐ Describe image (bekleme, Stop, Undo), varyasyon penceresi ve şeridi, paylaşma, çöpe atma
- ☐ GIF, video ve web link kayıtları

## Düzeltilenler
1. **Sayfa geçişleri.** 10 pt'lik kayma yüzünden SwiftUI sayfayı her karede yeniden boyuyor ve ekran sunucusunu
   bekliyordu. Artık yalnızca yumuşak geçiş var. A/B: 1000–1200 ms → yaklaşık 250 ms kayıp.
2. **Ok tuşunu basılı tutma.** Denetçi her sayfada yeniden çiziliyordu. Artık hızlı geçişte son sayfayı bekliyor;
   açık görsel de ContentView'da değil galeride tutuluyor, böylece kütüphane her sayfada yeniden süzülmüyor.
3. **İlk toz efekti.** Shader'lar artık açılıştan 2 sn sonra arka planda hazırlanıyor.
4. **Kütüphanenin tekrar tekrar okunması.** Liste parmak izi yalnızca bir kayıt değişince yeniden hesaplanıyor.
5. **Koleksiyon ve pano kapakları** artık Core Animation katmanı. Tek başına etkisi ölçülmedi.

6. **Denetçide scroll.** "Suggest" imleç Tags satırına gelince belirip etiketleri yeniden sardırıyor, altındaki her şeyi
   zıplatıyordu; artık yeri hep ayrılmış. Koleksiyon satırı da artık her scroll karesinde yeniden çizilmiyor.

## Kalanlar ve notlar
- **Tema değişimi:** tek seferlik 100–130 ms donma. `ThemeTransition` pencerenin görüntüsünü CPU'da çiziyor.
- **Settings açılışı:** yaklaşık 85 ms. Pencere tek karede kuruluyor.
- **Çöpe atma/geri alma, arama, detayda tek adım:** tek karelik 45–70 ms takılmalar.
- **Pinch:** hareket sırasında ara ara tek kare (33 ms) kaçıyor.
- **Boards sayfası** her çizimde bütün kayıtları dolaşıyor (`boardsPage`, `imagePaths`); büyük kütüphanede yavaşlar.
- **Dosyası kayıp görsel** detayda mesajsız boş görünür (`AssetDetailView.loadImage`; koddan okundu, denenmedi).

## Ölçümler
Geç kare sayısı / en kötü kare (ms). İdeal kare 16,7 ms. Birer koşu; ±1 kare fark gürültüdür.

| Senaryo | Önce | Sonra |
|---|---|---|
| scroll cold | 3 / 33 | 1 / 33 |
| scroll warm | 1 / 33 | 0 / 17 |
| hover | 0 / 17 | 0 / 17 |
| columns 6 | 1 / 33 | 1 / 33 |
| columns 2 | 0 / 17 | 0 / 17 |
| columns 4 | 1 / 33 | 1 / 33 |
| view panel open | 1 / 53 | 1 / 50 |
| view panel close | 0 / 17 | 1 / 33 |
| add menu open | 1 / 47 | 1 / 34 |
| add menu close | 0 / 17 | 0 / 17 |
| web link field | 1 / 67 | 2 / 41 |
| web link cancel | 1 / 34 | 1 / 33 |
| search open | 1 / 82 | 1 / 50 |
| search 's' | 1 / 78 | 2 / 56 |
| search 'se' | 1 / 42 | 1 / 33 |
| search 'seed 1' | 1 / 47 | 1 / 34 |
| search 'seed 12' | 1 / 53 | 1 / 33 |
| search '' | 1 / 52 | 1 / 53 |
| search close | 1 / 47 | 1 / 33 |
| filter color | 0 / 17 | 1 / 47 |
| filter clear | 1 / 48 | 1 / 43 |
| sort A-Z | 1 / 48 | 2 / 45 |
| sort newest | 1 / 33 | 1 / 33 |
| category trash | 1 / 34 | 1 / 33 |
| category all | 1 / 34 | 1 / 36 |
| select one | 1 / 33 | 1 / 34 |
| select extend | 1 / 33 | 0 / 17 |
| select all | 1 / 33 | 0 / 17 |
| select clear | 0 / 17 | 0 / 17 |
| card menu open | 1 / 50 | 1 / 34 |
| card menu close | 1 / 33 | 1 / 33 |
| trash card | 1 / 81 | 2 / 71 |
| undo trash | 1 / 76 | 1 / 66 |
| dust | 1 / 162 | 1 / 33 |
| drag files in | 2 / 50 | 1 / 33 |
| drag files out | 1 / 33 | 1 / 33 |
| page collections 1 | 2 / 54 | 1 / 43 |
| collection open 1 | 2 / 50 | 2 / 57 |
| collection back 1 | 7 / 66 | 1 / 50 |
| page boards 1 | 1 / 34 | 2 / 33 |
| page library 1 | 0 / 17 | 1 / 35 |
| page collections 2 | 10 / 76 | 1 / 43 |
| collection open 2 | 1 / 45 | 1 / 48 |
| collection back 2 | 7 / 71 | 1 / 34 |
| page boards 2 | 2 / 39 | 2 / 43 |
| page library 2 | 2 / 41 | 1 / 35 |
| settings open | 1 / 87 | 1 / 86 |
| settings close | 2 / 38 | 1 / 33 |
| shortcuts open | 1 / 44 | 1 / 63 |
| shortcuts close | 1 / 33 | 1 / 33 |
| theme 1 | 1 / 131 | 1 / 133 |
| theme 2 | 2 / 108 | 1 / 103 |
| open 1 | 2 / 79 | 2 / 64 |
| next 1.1 | 2 / 45 | 3 / 61 |
| next 1.2 | 2 / 46 | 2 / 34 |
| next 1.3 | 2 / 50 | 2 / 66 |
| prev 1 | 1 / 48 | 2 / 33 |
| zoom in 1 | 0 / 17 | 0 / 17 |
| zoom out 1 | 0 / 17 | 0 / 17 |
| inspector show 1 | 1 / 34 | 1 / 33 |
| next + insp 1 | 1 / 34 | 2 / 55 |
| key repeat 1 | 16 / 72 | 10 / 48 |
| collections menu 1 | 1 / 49 | 1 / 49 |
| collections menu x 1 | 1 / 33 | 1 / 33 |
| inspector hide 1 | 1 / 49 | 2 / 41 |
| close 1 | 1 / 37 | 1 / 34 |
| open 2 | 3 / 61 | 2 / 60 |
| next 2.1 | 1 / 49 | 2 / 33 |
| next 2.2 | 1 / 50 | 2 / 66 |
| next 2.3 | 1 / 33 | 2 / 41 |
| prev 2 | 1 / 44 | 2 / 36 |
| zoom in 2 | 0 / 17 | 0 / 17 |
| zoom out 2 | 0 / 17 | 1 / 33 |
| inspector show 2 | 1 / 47 | 1 / 33 |
| next + insp 2 | 1 / 33 | 1 / 35 |
| key repeat 2 | 15 / 71 | 10 / 60 |
| collections menu 2 | 1 / 65 | 1 / 46 |
| collections menu x 2 | 1 / 50 | 1 / 33 |
| inspector hide 2 | 1 / 33 | 1 / 34 |
| close 2 | 1 / 44 | 1 / 34 |

## Emoji paneli (27.12.2026)

macOS'un emoji penceresi yerine Magpie'nin kendi paneli var. Ölçüm: `-debugBench emoji`
(gerçek tuş, tıklama ve kaydırma olayları). Üç turun değerleri:

| Adım | Geç kare | En uzun kare |
|---|---|---|
| Açılış | 1-2 | 42-49 ms |
| Kaydırma (yaklaşık 670 kare) | 2-3 | 33 ms |
| Arama (4 harf) | 3-5 | 34-57 ms |
| Seçim | 2-3 | 38-56 ms |

Test aracı düzeltildi: `flicks(at:)` olayları pencerenin ekrandaki konumu kadar kayık gönderiyordu.
Sağ panelin kaydırması bu düzeltmeyle yeniden ölçüldü: 1 / 0 / 2 geç kare, en uzunu 33 ms.
