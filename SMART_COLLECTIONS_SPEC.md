# Akıllı koleksiyon önerileri — tasarım notu

> Durum: **Planlandı, henüz yapılmadı.** Ekran tasarımı Cape'te:
> Magpie → App screens → **"11 · Smart collection suggestions"**.

## Fikir

Magpie, henüz bir koleksiyonu olmayan (**Unsorted**) kayıtlara bakar ve
"bunlar bir arada duruyor gibi" dediği grupları **önerir**. Ayrıca yeni bir kayıt
mevcut bir koleksiyona çok benziyorsa onu oraya eklemeyi teklif eder.

**Temel kural:** Hiçbir şey otomatik olarak taşınmaz ya da eklenmez. Her zaman önce
kullanıcıya sorulur.

## Veriyi nereden toplar?

Gereken bilgilerin çoğu zaten Magpie'de var. Gruplamanın kendisi **yapay zeka
olmadan, bedava ve Mac'in üzerinde** çalışır.

| İpucu | Kaynak | Maliyet |
|---|---|---|
| **Birlikte kaydedilmiş** | `AssetItem.dateAdded`: kısa aralıklarla (örn. ~20 dk içinde) art arda yapılan kayıtlar | Bedava |
| **Aynı sayfa / site** | `AssetItem.sourceURL`: Safari eklentisinin kaydettiği sayfa linki, alan adı | Bedava |
| **Benzer renkler** | `AssetItem.dominantColorsHex`: zaten her resimden çıkarılıyor (`ColorIndex`) | Bedava |
| **Görsel benzerlik** | Apple Vision `VNGenerateImageFeaturePrintRequest`: Mac'te çalışır, internet gerekmez | Bedava |
| **Ortak etiketler / kelimeler** | `tags`, `title`, `prompt` | Bedava |
| **Gruba isim** | Varsayılan AI sağlayıcısı, birkaç küçük resme bakıp isim önerir | AI, isteğe bağlı |
| **Mevcut koleksiyona uyma** | Koleksiyonun renkleri, görsel benzerliği ve varsa tasarım dili (`designLanguage`) | Bedava (+ isteğe bağlı AI) |

### Nasıl gruplar (taslak)

1. Unsorted'daki görsel kayıtlar (image / gif / webLink ekran görüntüsü) alınır.
2. Her çift için bir "yakınlık puanı" hesaplanır: zaman yakınlığı + aynı site +
   renk benzerliği + görsel benzerlik + ortak etiketler. Her ipucunun bir ağırlığı olur.
3. Puanı yüksek olanlar kümelenir. Bir grup en az ~4 kayıt içermeli.
4. Her grubun **neden** önerildiği saklanır. Kartta bu nedenler küçük etiketler
   olarak görünür (örn. "Saved together · 18 min", "dribbble.com", "Similar colours").
5. Görsel benzerlik verisi (feature print) her resim için bir kez hesaplanıp önbelleğe
   alınır. Renk indeksi gibi arka planda yavaşça doldurulur.

## Ekranlar

### 1. Unsorted'daki öneri şeridi
- Library → **Unsorted** seçiliyken ızgaranın üstünde **"Suggested collections"**
  şeridi görünür: *"Magpie found 2 groups in Unsorted. Nothing moves until you say so."*
  Sağda **Hide suggestions** (önerileri gizle) seçeneği var.
- İki tür kart var:
  - **Yeni koleksiyon:** üst üste yelpaze gibi açılmış önizlemeler, AI'nin verdiği isim
    ve "✦ AI name" etiketi, kayıt sayısı, neden etiketleri. Butonlar:
    **Create collection** (Aqua) · **Review…** · ✕ (bu öneriyi kapat).
  - **Mevcut koleksiyona ekle:** *Fits "Typography"*. Butonlar:
    **Add to Typography** · **Review…** · ✕
- Fare bir kartın üstüne gelince alttaki ızgarada o gruba ait kayıtlar mavi çerçeve
  ve tik işaretiyle öne çıkar, diğerleri soluklaşır.

### 2. Review… penceresi
- Önerilen isim düzenlenebilir. Yanında **✦ Suggest another** (başka isim öner) butonu var.
- Gruptaki resimler ızgarada gösterilir. Tıklanan resim dışarıda bırakılır.
- Alttaki **Create · N** butonu seçili resim sayısını gösterir. Yanında **Cancel** var.

### 3. Kayıttan hemen sonra çıkan bildirim
- Yeni bir kayıt (sürükle-bırak, içe aktarma, Safari eklentisi) tek bir koleksiyona
  açıkça benziyorsa pencerenin altında birkaç saniyeliğine bir bildirim çıkar:
  *"This looks like 'Typography'"*. Butonlar: **Not now** / **Add**.
- Asla kendiliğinden eklemez.

### 4. Ayarlar
- Settings → General → **Suggest collections** switch'i (Aqua). Kapalıyken ne şerit
  ne bildirim görünür.

## Kurallar
- Kapatılan (✕) bir öneri tekrar gösterilmez. Aynı resim kümesi için hatırlanır.
- AI yalnızca bir öneri ekranda gösterildiğinde isim vermek için çağrılır.
  Sağlayıcı yoksa isim ortak etiketlerden ya da siteden türetilir.
- Arayüzdeki tüm metinler İngilizce olur (proje kuralı).
- Galeri performansı korunur: hesaplamalar ana iş parçacığının dışında yapılır,
  sonuçlar önbelleğe alınır, ızgara gereksiz yere yeniden çizilmez.

## Açık sorular
- Öneriler sadece Unsorted'da mı görünsün, yoksa Collections sekmesinde de bir kart olarak mı?
- "Birlikte kaydedilmiş" için zaman aralığı sabit mi olsun (20 dk), ayarlanabilir mi?
- Bir grubun en az kaç kayıt içermesi gerektiği: 4 mü, 5 mi?
