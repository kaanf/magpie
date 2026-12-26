# Magpie — контекст проекта для AI-ассистентов

> **Этот файл — главный источник правды о продукте.** Каждая новая AI-сессия должна
> прочитать его перед любой работой. Обновляй его, когда добавляешь крупные фичи.

---

## 1. Что это за продукт

**Magpie — нативное macOS-приложение для вайб-кодеров.**

Это персональная библиотека всего, из чего вайб-кодер собирает свои проекты:

- 🖼 **Референсы** — картинки, скриншоты дизайнов, видео (например, для фона сайта), гифки
- 🧩 **Skills** — markdown-инструкции для AI-агентов (Claude Code skills и подобные)
- 🔌 **MCP-серверы** — конфиги серверов Model Context Protocol (команда запуска, JSON-конфиг)
- 💻 **Сниппеты кода** — готовые кусочки кода, паттерны, шаблоны
- 🔗 **Веб-ссылки** — закладки с автоматическими скриншотами страниц
- ✍️ **Промпты** — AI-промпты хранятся прямо в карточке любого ассета

**Ключевая идея:** пользователь собирает ассеты в **Проекты** (Projects), а потом
**одной кнопкой экспортирует проект как «context pack»** — папку с файлами,
`CONTEXT.md` и `manifest.json`, которую можно положить в репозиторий, чтобы
AI-агент (Claude Code и т.п.) построил проект на основе этих материалов.

### Кто пользователь

Вайб-кодеры: люди, которые делают проекты с помощью AI-агентов, часто без глубокого
опыта программирования. Им нужно одно место для хранения «строительных блоков»
и быстрый способ скормить их нейросети.

### Чем НЕ является

- Это не клон GatherOS — от него взят только визуальный стиль (исходное дизайн-ТЗ
  хранится локально у владельца и не входит в публичный репозиторий).
- Это не дизайнерская библиотека типа Eagle — дизайн-референсы лишь один из типов контента.

---

## 2. Текущее состояние (что уже работает)

### Библиотека (вкладка Library)
- Masonry-сетка (Pinterest-style), колонки 2–6 через слайдер
- **Тулбар — одна строка** (второй строки больше нет) на **отдельной полосе** Golden Gate 56 pt (`ToolbarBand` в `MagpieToolbar.swift`: непрозрачный градиент + линия снизу; без живого блюра). Светофор — НАСТОЯЩИЕ системные кнопки, по центру полосы в одной строке с тулбаром: `WindowChrome.layoutTrafficLights` увеличивает `NSTitlebarContainerView` до 56 pt и ставит кнопки (приём Electron `trafficLightPosition`), переприменяется на resize/key/screen/выход из full screen. НЕ NSToolbar/`.toolbar` (на Golden Gate даёт стеклянные капсулы и мешает кликам). Строка любого экрана: `WindowChrome.shared.toolbarRowTop` + `.padding(.leading, lightsInset)`. Поиск — точно по центру. В окне настроек — системные кнопки через `NSWindow.standardWindowButton(_:for:)` (`AquaTrafficLights`), не рисованные. «My Library» — `AquaPopUpLabel`, поиск — `.aquaSearchField`.
  **Тулбар — один на всё приложение, источник правды — `MagpieToolbar.swift`**:
  `MagpieToolbar` (полоса + строка), `ToolbarTitle`, `ToolbarIconButton` (круглая
  линза 28, pressed = серый), `ToolbarTextButton`, `ToolbarPrimaryButton` (синий гель),
  `ToolbarSegments`/`ToolbarSegment`, `ToolbarDivider`, `ToolbarMetrics` (всё 28 pt).
  Библиотека, просмотр ассета и доска только раскладывают эти детали — НЕ рисовать
  свои кнопки тулбара. Разделителя рядом со светофором НЕТ (решение владельца).
  Справа: кнопка **View** (`slider.horizontal.3`, только на вкладке Library) · синяя
  кнопка вкладки (`primaryAction`: «+ Add» / «+ New Collection» / «+ New Board») · капсула
  [тема | настройки]; без разделителей. Синяя кнопка — одна и той же ширины (144) на
  всех вкладках, меняется только подпись, без движения. Отступ справа = отступу светофора
  слева на всех экранах (`ToolbarMetrics.edgeMargin`, 19). В шапках
  страниц кнопки «New …» НЕТ (дубль). View открывает одну панель-поповер (`viewPanel`): Show
  (All/Unsorted/Trash), Color, Sort (сегменты `ViewPanelSegments`), Columns.
  Бейдж на кнопке = число настроек не по умолчанию. Не дробить обратно на
  отдельные иконки — владелец счёл это перегруженным.
- Клик вне поля поиска снимает фокус (локальный `NSEvent`-монитор в `GallerySearchField`)
- Сетка библиотеки и коллекций — ОДНА: виртуальная masonry «единый стол»
  (`VirtualMasonryGrid.swift`, `GalleryGridView.masonryGrid`). Старая колоночная сетка
  (LazyVStack на колонку, `matchedGeometryEffect`, `pinchToResize`) и флаг `virtualGrid`
  удалены. **Карточки рисует Core Animation, НЕ SwiftUI** (`CardLayerCanvas.swift`):
  один AppKit-вью, на каждую карточку — `CALayer` (тамбнейл из `ImageCache`, бейдж
  GIF, иконка видео, подпись ссылки — нативными слоями; текстовые карточки и ссылка
  без скриншота — растр `AssetCardView(rasterOnly: true)` через `ImageRenderer`).
  Причина (замерено Time Profiler): при смене колонок SwiftUI пересчитывал сотни
  карточек в одном кадре → пропуски кадров. Теперь `VirtualMasonryGrid` решает
  (раскладка, какие карточки, откуда), а холст только ставит фреймы и отдаёт CA
  анимацию — во время движения главный поток не работает. Ховер/клик считаются
  по фреймам в самом вью (`onHover`/`onSelect`), кадр карточки для пыли пишется в
  `CardFrameTracker` оттуда же. Карточка сохраняет слой в любой колонке; любой
  закешированный размер тамбнейла показывается сразу, чёткий догружается тихо.
  `VirtualMasonryGrid` разделён: внешний вью строит раскладку (`makeLayout`
  читает все ассеты — O(библиотеки)), внутренний `VirtualMasonryGridBody` держит
  состояние пинча/движения — его изменения НЕ перезапускают `makeLayout`.
  Число колонок — `GridColumns.shared` (@Observable, ключ `GridDensity.key`), НЕ
  `@AppStorage` в галерее: иначе каждый пинч перерисовывал всю галерею.
- Пинч на трекпаде, как в Atlas: пока пальцы двигаются —
  раскладка НЕ меняется, только GPU-масштаб холста от точки пинча; когда пальцы
  отпущены — ближайшее число колонок (2–12), карточки переезжают одним движением,
  карточка под пальцами остаётся на той же высоте; пружина 0.32 с без отскока
  (`CardLayerMotion.spring`). Отступы сужаются с плотностью. Переезд — FLIP: слой
  ставится один раз в новый фрейм, CA-анимация `transform` везёт его со старого
  места (`CanvasMotion`: from-rect'ы + токен) — НЕ анимировать bounds/position
  слоёв и НЕ возвращать карточки в SwiftUI. Масштаб пинча — `sublayerTransform`
  холста (якорь в точках холста). У карточек библиотеки
  НЕТ тени (решение владельца; пробовали и лёгкую готовой картинкой — тоже убрали).
  Живые тени ×200 карточек = 50 мс/кадр при зуме.
  Пинч читается из AppKit (`NSEvent` magnify, `MagnifyMonitor`), НЕ `MagnifyGesture`
  (тот «залипал» в ScrollView); галерея передаёт `pinchEnabled`. Пока сетка в
  движении — `interactive: false` у холста (нет ховера и кликов).
  Добавление/удаление/сортировка в виртуальной сетке — тот же FLIP
  (`applyListChange`): оставшиеся карточки переезжают на новые места, новые
  проявляются, удалённая исчезает сразу (её место занимает пыль). Большие
  замены (>24 карточек: другая категория, поиск) — без анимации. Тест:
  `-debugListChange YES`.
  Скроллбаров НЕТ во всём приложении (`.scrollIndicators(.never)` на корне в
  `MagpieApp`, решение владельца): классический скроллбар появлялся посреди
  зума и сужал сетку. Не включать обратно `.automatic`/`.visible`.
  Тест: `-debugPinch YES` (печатает `PINCH …` время кадров по фазам).
  **Скролл:** пока сетка движется, новые тамбнейлы ставятся на экран очередью
  (`CardCanvasView.enqueue`, ~2.4 MP за кадр, ближние к центру первыми) —
  иначе несколько больших картинок грузились в GPU в одном кадре; в покое —
  сразу. Ховер во время скролла не рисуется (карточка под курсором
  отслеживается для правого клика/пыли), возвращается через 0.25 с.
  Замер: `-debugScroll YES` (`ScrollProbe.swift`) — сводка `SCROLL …` по
  каждому скроллу (пропущенные кадры, ms/s, какая работа была в опоздавшем
  кадре) в консоль и `~/Library/Logs/Magpie/scroll.log`. Замер 26.12.2026:
  главный поток укладывается (обновление ≤2 мс), остаточные хитчи — на
  стороне рендера/GPU; запись экрана сама добавляет пропуски кадров.
- Поиск — плоская капсула (заливка `fg(0.06)`, без тени), расширяется при фокусе, подсказка ⌘F.
  Вкладки Library/Collections/Boards — НЕ в тулбаре, а в **плавающем доке внизу по центру**
  (`navigationDock` → `LeopardSegmented` в `GalleryGridView.swift`): сегментированный
  контрол в стиле Mac OS X Leopard (текстурный тулбар) — одна глянцевая капсула (светлая
  тема — серебро, тёмная — графит), равные сегменты, гравированные разделители и подписи;
  выбранный сегмент «вдавлен» (`LeopardPressedFill`: тёмный графит + внутренняя тень) —
  ОДНА заливка на весь контрол, сдвигается `offset` по индексу и перекрывает соседние
  разделители (НЕ `matchedGeometryEffect` — с ним заливка съезжала влево на каждом сегменте). **Графит, НЕ синий** — синий Aqua-гель только у «+ Add»
  (решение владельца). Без живого блюра (пересчитывался бы на каждом кадре скролла). Контент оставляет снизу `dockClearance` (112).
  **Затухание краёв ВРЕМЕННО ВЫКЛЮЧЕНО** (решение владельца; маска закомментирована в `ScrollEdgeFade.body`, вместо неё `.clipped()` — без него карточки видны сквозь тулбар; отступы контента остались). Когда включено (`ScrollEdgeFade`, `.scrollEdgeFade()`): сверху 28 pt
  прямо под тулбаром (НЕ включается по скроллу — решение владельца; в покое его занимает
  верхний отступ контента), снизу 96 pt — карточки растворяются под доком.
- Смена темы — кроссфейд снимка окна (`ThemeTransition` в `Theme.swift`, GPU, 0.18 с);
  менять тему только через `ThemeStore.shared.setMode` / `toggle()`
- Меню Magpie: «About Magpie» и «Settings… ⌘,» открывают внутриоконные настройки
  (нет `Settings`-сцены → macOS сам не добавляет пункт; уведомление `.magpieOpenSettings`)
- Категории: All / Unsorted / Trash (мягкое удаление с восстановлением)
- Поиск (иконка → разворачивается, ⌘F): по названию, промпту, заметкам, тегам, коду
- Сортировка: Most recent / Oldest / Name A–Z / Name Z–A
- **Фильтр по 7 цветам** — кружки в тулбаре; доминантные цвета извлекаются при
  импорте и фоново для старых ассетов (`ColorIndex.swift`)
- Карточки коллекций со стопкой превью над сеткой («N saves») — **временно скрыты** (`AppFeatures.libraryCollectionRow = false`, решение владельца)
- Drag & Drop из Finder, импорт через диалог, FAB-меню (+)
- **Удаление «в пыль»** (как щелчок Таноса): Move to Trash / Delete Permanently из
  правого клика — карточка рассыпается на песчинки (1 на point), их уносит
  симуляция воздуха (stable fluids). Шейдеры и симуляция взяты из референса
  БЕЗ изменений (папка `Magpie/DustEffect/`: `DustFluidSimulation.swift`,
  `Shaders/DustEffectShaders.metal`, `Shaders/DustFluidShaders.metal`,
  `Shaders/loki*.metal`; лицензией занимается владелец); macOS-хост —
  `DustEffect/DustEffect.swift` (`DustOverlayView` повторяет iOS-шный
  `DustEffectLayer` из референса; сам файл удалён). Снимок карточки —
  в момент открытия меню (`DustEffect.capture`), кадр — только у карточки под
  курсором (`CardFrameProbe`, НЕ вешать ридеры геометрии на каждую карточку).
  Из открытого просмотра (⌘⌫) — без пыли. Reduce Motion → без эффекта. Проверка:
  `--args -debugDust YES` (рассыпает кусок окна) / `-debugDustOnMenu YES` (пыль
  при открытии меню, ничего не удаляя).
- **Кастомное контекстное меню** (правый клик) — тёмная плашка с затемнённым
  фоном вместо нативного меню (`CustomContextMenu.swift`): Open, Copy Prompt,
  Copy Image, Add to Collection/Project (под-страницы), Duplicate, Reveal in
  Finder, Export, Move to Trash; в корзине — Restore / Delete Permanently
- **Зум интерфейса** ⌘+/⌘−/⌘0 (как в Notes), сохраняется (`uiZoom` в AppStorage)
- **Анимации**: общие кривые движения в теме (`overlayMotion`, `uiMotion`),
  скользящие капсула таба и подчёркивание категории, единый ховер карточек
  (`hoverLift`), плавный zoom открытия/закрытия просмотра

### Типы ассетов (`AssetItem.assetType`)
- `image`, `gif`, `video` — файлы копируются в сэндбокс, превью кешируются
- `webLink` — скриншот страницы генерируется автоматически (`WebsiteScreenshotManager`)
- `codeSnippet` — код с подсветкой языка
- `mcpServer` — конфиг MCP-сервера (JSON в `codeContent`, команда в `codeLanguage`)
- `skill` — markdown-инструкция для AI-агента

### Detail View (просмотр ассета)
- Дизайн — Cape → «Golden Gate × Aqua» → кадр 05. Открывается кликом по карточке, ←/→, Esc — закрыть.
- **Один тулбар на окно**: пока открыт просмотр, верх окна занимает ЕГО полоса —
  тот же `MagpieToolbar` (56 pt, `MagpieToolbar.swift`), что и у
  библиотеки, с настоящим светофором (`WindowChrome.lightsInset/toolbarRowTop`).
  Не рисовать второй тулбар/скрим поверх. Все контролы строки — высотой 28
  (`controlHeight`). Группы по задаче: ‹ › (пред./след.), название + «Библиотека/
  коллекция · N of M» (`contextTitle`), − 100% + (зум ступенями, image/gif),
  [Share | Save (| Copy code)] одной сегментной капсулой (`exportGroup`), Trash —
  отдельно (деструктивное). Переключатель инспектора + ✕ (`viewControls`) стоят на
  самом инспекторе, а когда он скрыт — в конце строки.
- **Просмотр открывается с закрытым инспектором** (решение владельца;
  `detailInspectorOpen` сбрасывается при закрытии), кнопка — в тулбаре.
- **Инспектор — по Golden Gate** (`inspectorPane`): НЕ плавающая карточка, а соседняя
  панель во всю высоту окна (от верхнего края до нижнего, полоса тулбара — только над
  контентом), полупрозрачный тон (чуть темнее контента; НЕ живой `.thickMaterial` —
  его блюр пересчитывался каждый кадр), одна прямая граница: тёмная линия + светлый
  блик. Размытый фон просвечивает. Ширина 348 (`InspectorView.width`); фон/границу
  рисует панель, не `InspectorView`. Скрытый инспектор НЕ удаляется (ширина 0) —
  иначе каждое открытие строило его заново (~150 мс в одном кадре).
- **Производительность просмотра** (замерено, 26.12.2026): картинку и размытый фон
  рисует Core Animation (`ViewerLayers.swift`: `ViewerImageLayer` — слой с contents,
  зум/сдвиг — transform; `ViewerBackdrop` — фон один раз размывается из тамбнейла
  64 px через CoreImage и кешируется). НЕ возвращать SwiftUI `Image` + `.blur` —
  SwiftUI перерисовывал большую картинку на CPU в каждом кадре анимации. Листание —
  без `withAnimation` (смена картинки — CATransition-фейд слоя). Открытие/закрытие —
  только `.opacity` на своём контейнере в `GalleryGridView` (scale-переход стоил
  ~400 мс пропусков).
- **Переход сетка ↔ просмотр** (как в Atlas, `HeroTransition.swift`; числа измерены
  покадрово по записи Atlas): карточки на экране **отталкиваются** строго от нажатой
  (радиально, размер НЕ меняется, ближние чуть дальше дальних) и гаснут, картинка
  летит в кадр просмотра на ТОЙ ЖЕ пружине (response 0.24, damping 0.85); при
  закрытии — наоборот. Всё на CA: `CardLayer.scatter/gather`, летящая копия — один
  слой в оверлее над окном (`HeroFlight`). Запуск — по смене `selectedID` в
  `CardCanvasView`; полёт стартует в том же кадре к расчётному месту (`takeOff`),
  просмотр потом уточняет цель (`startOpen`/`retarget`). НЕ ломать:
  размытый фон просмотра лежит ПОД карточками библиотеки (`ViewerStageBackdrop` в
  `GalleryGridView`, один CA-фейд 0.15 с с первого кадра), сам `AssetDetailView`
  прозрачный — вернуть фон в него = снова закрыть разлёт или ждать; размытие готовится
  заранее при ховере/нажатии из тамбнейла карточки (`ViewerBackdrop.prepare`);
  после разлёта библиотека скрывается (`libraryHideAnimation`) и не ловит клики;
  летящая копия несёт ту же тень и обводку, что и картинка просмотра (`SoftShadow.viewer`),
  иначе тень появлялась рывком после посадки; оверлей полёта обрезан по нижнему краю тулбара (иначе карточка, наполовину ушедшая под тулбар, рисовалась поверх него); пружины полёта аддитивные (перезапуск гасил скорость, картинка ползла), размер —
  `bounds.size.width/height` отдельно; библиотека держит ширину окна, пока открыт
  просмотр (`libraryPinnedWidth`), иначе инспектор перекладывал сетку посреди анимации.
  Без полёта (карточка вне экрана, зум, не image) —
  только разлёт/сбор. Reduce Motion → старое поведение. Проверка (DEBUG):
  `-debugOpenMenu hero` (+ `-debugHeroSlow YES` — в 6 раз медленнее,
  `-debugHeroOff YES` — выключить для сравнения замеров). Поля инспектора —
  `InlineEditableText` (текст → поле ввода по клику), промпт — `Text` до клика:
  NSTextField/NSTextView стоили CPU-отрисовку глифов на каждом листании. Фон окна
  библиотеки (`LibraryAmbientBackground`) — тоже заранее размытая картинка.
  Замер: `-debugOpenMenu detailBench` (DEBUG, `DetailBench.swift`) — открывает,
  листает, прячет/показывает инспектор, закрывает; сводка в консоль и
  `~/Library/Logs/Magpie/detail.log`.
- Кнопки Aqua (`AquaGel`/`AquaSecondary`) клипуют блик по форме: на круглой кнопке
  блик-капсула вылезал за обод и «срезал» верх.
- Фон — размытая копия самой картинки + виньетка (решение владельца: НЕ убирать, даже
  ради плоского Golden Gate); сцена прозрачная поверх него, картинка радиус 10,
  внизу филмстрип (до 7 соседей, `FilmstripThumb`). Боковых круглых стрелок больше нет.
- Содержимое инспектора: заголовок (редактируется) + мета (формат · размер · вес · дата),
  палитра `AquaBead` + поле hex (клик — копия), бокс Source/Note, Image prompt
  (копия, AI-описание), Collections и Tags чипами (`InspectorChip`/`InspectorAddChip`,
  Auto-tag справа от заголовка), внизу закреплены «Copy prompt» + синий гель
  «Generate variation» (для ссылок — «Visit site»). Вкладки Info/Prompt/Activity из
  макета пока не сделаны (нет данных для Activity).

### Данные
- SwiftData, модель `AssetItem` (один файл = один ассет, плоская модель)
- Группировка: `collectionName: String?` (одно значение на ассет, НЕ many-to-many).
  Поле `spaceName` (бывшие «Проекты») оставлено в модели, но в UI не используется:
  Проекты объединены с Коллекциями (вкладки теперь Library / Collections / Boards).
- **Коллекции — реальные объекты** (`AssetCollection`, см. `AssetCollection.swift`):
  отдельная SwiftData-сущность `{ id, name, dateAdded }`. Ассет по-прежнему
  ссылается на коллекцию по имени (`collectionName`), поэтому вся группировка/
  фильтр/экспорт работают как раньше. Сущность нужна, чтобы коллекция могла быть
  **пустой** (создал → потом наполняешь) и не исчезала. На вкладке Collections —
  карточка «New collection» (`NewCollectionSheet`), правый клик по коллекции —
  Export / Delete (Delete только убирает метку с ассетов, сами ассеты остаются).
  Клик по коллекции открывает её **внутри вкладки Collections** отдельным экраном
  (`collectionDetailView`: «← Collections», название, masonry-сетка её ассетов,
  меню Export/Delete) — НЕ переходом в Library с фильтром. Состояние —
  `openCollection: String?`; «Unassigned» открывается так же (read-only).
  Правый клик по ассету → «Add to Collection» → «New Collection…» создаёт коллекцию
  на месте. Старые имена коллекций с ассетов один раз поднимаются в объекты
  (`seedCollectionsFromAssets`, идемпотентно).
- Файлы: `~/Library/Application Support/MagpieAssets/`
- Кеш изображений: `ImageCache` (`ImageCache.swift`) — два уровня: память (NSCache,
  бюджет зависит от RAM) + диск (`~/Library/Caches/<bundle>/Thumbnails`, JPEG/PNG,
  ключ — путь + mtime оригинала, переживает перезапуск). Размеры тамбнейлов
  квантуются в бакеты 200…1600 px. На диск (`Thumbnails-v2`, JPEG q0.75) тамбнейл пишется
  только если оригинал > 1.5× бакета — иначе декодируется из оригинала (не дублируем).
  Скриншоты сайтов (`WebsiteScreenshotManager`) — `.nonPersistent()` store, без дискового кеша. Декод только вне главного потока и сразу
  (`ShouldCacheImmediately`); одинаковые запросы склеиваются, параллельность
  ограничена `AsyncGate`. Полные изображения > 8192 px даунсемплятся.
- Галерея: фильтр/сортировка, masonry-раскладка и группы коллекций мемоизируются
  в `GalleryDerivedCache` (пересчёт только при смене входных данных); поиск с
  дебаунсом 150 мс. **Против лишних перерисовок:** сигнатура читает только нужные
  поля (`Fields`: base/title/colors/text — текст только при активном поиске, цвета
  только при цветовом фильтре), т.к. чтение SwiftData-свойства в `body` подписывает
  вью на него. Набираемый текст поиска живёт в `GallerySearchField`, в галерею
  попадает только применённый `debouncedSearch` (единый источник правды). Состояние
  только галереи (категория, колонки, импорт) — в `GalleryGridView`, не в
  `ContentView`; в `ContentView` список фильтруется вне `GeometryReader`.
  `AssetCardView` — `Equatable` (`.equatable()`), замыкания в сравнении игнорируются. Импорт файлов (копирование/запись) — вне главного потока
  (`copyFileToSandboxAsync` / `saveImageDataAsync`). Цвета при бэкфилле пишутся
  пачками, чтобы не перерисовывать сетку на каждый ассет.

### Экспорт коллекции (build pack)
- Правый клик по коллекции (или меню «…» внутри коллекции) → **Export for…** →
  выбор формата: **Claude Code / AGENTS.md / Generic** (`ExportTarget`).
- После выбора формата всплывает окно **`ExportGoalSheet`** — свободное поле
  «What are you building?», куда пользователь пишет цель проекта (сайт/приложение/
  бот, стек, аудитория). Текст опционален и идёт секцией **🎯 Goal** в entry-файл,
  `context.md` и в `manifest.json` (`goal`); пусто → нейросеть выводит цель из
  материалов. Передаётся через `pendingExport`/`PendingExport` в `export(…, goal:)`.
- Создаёт **двухуровневую** папку-бриф, из которой нейросеть строит проект:
  - **entry-файл** (`CLAUDE.md` / `AGENTS.md` / `README.md`) — короткий «пульт»:
    что это, карта папок и секция **▶ Start** (по слову «start» нейросеть читает
    `context.md` и строит проект; формулировка универсальная, не только сайт).
  - **`context.md`** — каталог: каждый ассет с метаданными (описание, промпт
    генерации, палитра, размеры, теги, источник, путь к файлу).
  - Контент по папкам: `images/` (медиа), `snippets/` (код); скиллы и MCP кладутся
    по месту формата.
  - **Авто-настройка для Claude Code**: скиллы → `.claude/skills/<slug>/SKILL.md`,
    MCP → `.mcp.json` в корне (сессия Claude Code в папке работает сразу). Для
    AGENTS/Generic — `skills/<slug>.md` и `mcp/mcp.json`.
  - `manifest.json` — машиночитаемый индекс.
- Вся логика в `ContextPackExporter.swift` (один `writePack` + дескриптор `Layout`
  на формат).
- **Design language** (`DesignLanguage.swift`): меню коллекции → «Design language…»
  открывает `DesignLanguageSheet`. AI по умолчанию смотрит до 12 картинок коллекции
  (картинки/гифки/скриншоты ссылок, уменьшены до 1024 px JPEG) + их палитры/теги/
  промпты и пишет markdown-стайлгайд (палитра с ролями, типографика, отступы,
  формы, компоненты, Do/Don't, CSS-токены). Хранится на коллекции
  (`AssetCollection.designLanguage` / `designLanguageDate`), при экспорте пишется
  как `design.md` (+ шаг в ▶ Start, поле `designLanguage` в manifest; MCP-экспорт тоже).
  Мульти-картиночный вызов — `AIClient.visionChat(images:)`.

### Настройки — окно (Settings)
- Шестерёнка в правом верхнем углу открывает **модальное окно по центру**
  (`showSettings` + `settingsOverlay` в `GalleryGridView.swift`; контент —
  `SettingsView.swift`). Затемнённый фон, закрытие по клику вне / ✕ / Esc
  (Esc — локальный `NSEvent`-монитор на keyCode 53, как в `BoardView`).
- Вкладки (левый сайдбар): **General**, **Libraries**, **AI Providers**,
  **CLI Agents**, **About**.
  - **General** — разделы Content (Import from ~/.claude, Load Demo), Storage
    (очистка кеша — НЕ здесь, а в Libraries → карточка хранилища: «Clear cache», `AppCache.clear()` = тамбнейлы + WebKit-кеш, куки/логины остаются; после очистки размер пересчитывается), Global Screenshot Hotkey. Тумблера темы здесь НЕТ — он
    живёт кнопкой sun/moon рядом с шестерёнкой в тулбаре (не дублировать).
  - **Libraries** (`LibrariesSettingsView`, самодостаточна: свой `@Query<Library>`
    + `modelContext`) — список всех библиотек (активная помечена «ACTIVE» +
    счётчик), на каждой: Switch / Export (.zip) / Rename (инлайн) / Delete (с
    подтверждением; последнюю удалить нельзя). Плюс New Library и Import (ZIP).
    Активная библиотека меняется через общий `@AppStorage("activeLibraryID")`;
    `GalleryGridView.onChange` сбрасывает фильтры/выбор при любом переключении.
- **AI Providers** — подключение нейросетей по API-ключу. Провайдеры в
  `AIProvider.swift`: OpenRouter, OpenAI, Anthropic, Google Gemini, xAI (Grok),
  DeepSeek, Mistral, Ollama (local), **Claude Code (subscription)**. Ключ → **Keychain** (`KeychainStore.swift`),
  НИКОГДА не в UserDefaults/логах; ввод через `SecureField` с показом/скрытием.
  Кнопка **Test connection** (`AIProviderStore.swift` → `ProviderConnectionService`,
  async URLSession): OpenAI-совм. `GET /models` (Bearer), Anthropic `GET /v1/models`
  (`x-api-key`+`anthropic-version`), Gemini `GET /v1beta/models?key=`, Ollama
  `GET /api/tags`. Несекретное (модель, baseURL для Ollama, провайдер по
  умолчанию) — в UserDefaults.
  **Claude Code (subscription)** (`ProviderKind.claudeCode`, `ClaudeCodeRunner.swift`) —
  без ключа: запускает установленный у пользователя `claude -p` (его вход Pro/Max).
  Прямые запросы к API с токеном подписки запрещены правилами Anthropic — только
  через сам CLI. Каждый вызов изолирован: пустая temp-папка, `--setting-sources ""`,
  `--strict-mcp-config`, инструменты — ничего (текст) или только `Read` (картинка
  копируется в temp-папку). Test = `claude auth status` (без расхода лимита).
  Модели — алиасы `sonnet/haiku/opus/fable`. Генерацию картинок не умеет. Сами AI-фичи (Generate variation, auto-tag,
  генерация context.md) — ещё не подключены к этим ключам (следующий шаг).
- **CLI Agents** — Claude Code (`claude`), Codex CLI (`codex`), Antigravity CLI
  (`antigravity`, замена Gemini CLI), Gemini CLI (`gemini`, legacy).
  `CLIAgent.swift` + `CLIAgentDetector` детектит установку через login-shell
  (`/bin/zsh -lic 'command -v …'`) + `--version`; не найдено → показывает команды
  установки/авторизации (копируются). Выбор «агента по умолчанию».

### Доски (Space / Board) — мудборд-холст
- Вход: вкладка **Boards** в верхнем меню (третья вкладка) — общая коллекция
  всех досок пользователя, карточками; кнопка «New board» (`NewBoardSheet`),
  открытие по клику, правый клик — дублировать/удалить.
- Доски глобальные (не привязаны к группировке). Модели `Board` и `BoardItem` в
  `BoardModels.swift`; поле `Board.projectName` оставлено в модели, но в UI не
  используется (создаются с пустым значением).
- `BoardView` — экран доски: холст с точечной сеткой (по теме), пан/зум (жесты +
  кнопки «− % +» + скролл/пинч), камера сохраняется в `Board`.
  Камеру НЕ писать в `Board` на каждом событии скролла: запись обновляет `@Query`
  досок в галерее и перерисовывает всё окно (замер: 30–50 fps вместо 60) — только
  `vm.schedulePersist` (через 0.3 с покоя) или `persist` в конце жеста/при закрытии.
  Точки сетки — одна плитка-битмап (`DotTile`, `.tiledImage`), не отдельные фигуры и
  не один общий Path (он ещё медленнее).
- Дизайн — Cape → «Golden Gate × Aqua» → кадр 07 Board: сверху та же полоса
  `ToolbarBand` с настоящим светофором (‹ круглая линза, название слева, справа
  как в просмотре ассета (решение владельца): капсула иконок Share | Save PNG и круглая
  линза Library, без текста и без синего геля; Share — системное меню с PNG),
  слева палитра на `BoardPanelSurface` (выбранный инструмент — серый `AquaPressed`,
  НЕ синий), панель действий — светлая, ПОД выделенным элементом, зум — Aqua-сегменты
  «− % +», слева внизу мини-карта (`BoardMinimap.swift`, клик/перетаскивание —
  переход). Дока Library/Collections/Boards на доске НЕТ (решение владельца), выход — ‹.
  **Открытие по шагам** (`BoardStage`/`stageBoard` в `GalleryGridView`): сразу пустой холст,
  затем доска, тулбар, элементы и панели (~0.25 с) — всё в одном кадре давало фриз ~70 мс.
  Library-панель строится только при первом открытии (`boardPanelLoaded`).
  Тулбар при этом меняется БЕЗ анимации, в одном кадре (решение владельца): пустой холст
  не перекрывает полосу (`BoardBackdrop`), доска тает единым слоем (`.compositingGroup`),
  слоты закрывшегося экрана держатся до смены (`SlotMemory`).
  То же при смене вкладок Library/Collections/Boards и Trash: `.transaction(value:)` на `appActions`. Скриншот: `MAGPIE_STORE_DIR=<tmp> … -debugOpenMenu board` создаёт демо-доску
  в тестовой базе (`DebugSeed.demoBoard`).
- Элементы (`BoardItem`): картинки из библиотеки (ссылка по `assetID`), заметки,
  текст, фигуры (rectangle/ellipse/triangle/line/arrow/elbow), фреймы.
- Левый тулбар (`BoardToolbar`): Select, Add image, Note, Text, Shapes (флайаут),
  Frame, Undo/Redo, Export. Панель действий над элементом (`BoardSelectionToolbar`):
  duplicate, copy, на передний/задний план, lock, delete. Форматирование текста —
  `BoardTextToolbar`. Выбор картинок — `BoardLibraryPanel` (мультивыбор).
- Undo/redo — снимки раскладки (`BoardItemSnapshot`). Экспорт доски в PNG —
  `ImageRenderer` (`BoardExportView`), без сетки и тулбаров.
- Горячие клавиши: V/R/E/Y/L/A/B (инструменты), ⌘Z/⌘⇧Z (undo/redo), Delete, Esc.
- Состояние одной открытой доски держит `BoardViewModel` (камера, инструмент,
  выделение, история). Удалённый из библиотеки ассет молча убирается с доски.

### MCP-сервер (агенты подключаются к библиотеке)

Приложение умеет **само быть MCP-сервером**: запущенный Magpie поднимает
локальный HTTP-эндпоинт `http://127.0.0.1:<порт>/mcp`, к которому подключается
AI-агент (Claude Code, Cursor и т.п.). Агент может **искать** в библиотеке и
**брать** ассеты (картинки/сниппеты/скиллы/MCP-конфиги — для медиа отдаётся
абсолютный путь к файлу, агент читает байты сам), а также **создавать**
библиотеки/коллекции, **добавлять** ассеты и **экспортировать** коллекцию в
context-pack. Всё пишется через тот же `ModelContext`, что и UI, поэтому сетка
обновляется вживую.

Архитектура — два слоя (плюс ядро):
- `MCPLibraryService.swift` — **ядро**: все операции (list/search/get, create
  library/collection, add image/snippet/link/skill/mcp, add-to-collection/tags/
  prompt, export). Чистые методы на `ModelContext`, переиспользуют `AssetIngest`-
  логику (`FileManagerHelper`, `ColorIndexer`, `WebsiteScreenshotManager`) и
  `ContextPackExporter.writePack` (его сделали `internal` ради неинтерактивного
  экспорта без save-панели). Возвращают Codable-DTO.
- `MCPHTTPServer.swift` — **транспорт**: мини HTTP/1.1 на `Network.framework`
  (`NWListener`), биндится **только на 127.0.0.1** (`requiredLocalEndpoint =
  .ipv4(.loopback)`, БЕЗ `on:` — иначе конфликт портов и сокет не поднимется),
  проверяет `Authorization: Bearer <token>`. Без сторонних зависимостей.
- `MCPServer.swift` — **протокол**: JSON-RPC 2.0 + MCP (`initialize`/`tools/list`/
  `tools/call`), 16 инструментов с JSON-схемами, диспетчеризация в ядро. Результат
  инструмента — текстовый блок с JSON. Тут же `MCPCapability` — 5 групп разрешений
  (browse/create/add/edit/export), читаются **вживую** из UserDefaults
  (`mcpCap_<group>`, отсутствие ключа = включено): выключенная группа прячет свои
  инструменты из `tools/list` и отклоняется на вызове.
- `MCPServerManager.swift` — **жизненный цикл** (синглтон `.shared`, как
  `ImageCache.shared`): хранит токен/порт/флаг в UserDefaults, старт/стоп сервера.
  Конфигурируется и стартует в `ContentView.onAppear`
  (`MCPServerManager.shared.configure(container:)` + `startIfEnabled()`).
- UI — вкладка **Settings → MCP Server** (`MCPSettingsView` в `SettingsView.swift`):
  главный тумблер + статус. Когда сервер **включён**, ниже раскрываются (а при
  выключении — прячутся) порт, endpoint, токен, кнопки «Copy Claude Code command» /
  «Copy JSON config» и секция **Permissions** — 5 тумблеров возможностей
  (`mcpCap_*`), применяются сразу.

Безопасность: только loopback, доступ по токену, тумблер по умолчанию **выключен**,
API умеет лишь операции с библиотекой (не произвольный файловый доступ/запуск
команд). Песочница и так выключена, поэтому к этому относимся серьёзно. Сервер
работает только пока приложение запущено. Проверка без полноценного клиента —
`curl -X POST http://127.0.0.1:4319/mcp -H "Authorization: Bearer <token>" -d
'{"jsonrpc":"2.0","id":1,"method":"tools/list"}'` (порт/токен — в Settings → MCP).

### Safari-расширение (сохранение из браузера)

Отдельный таргет **`MagpieSafariExtension`** (папка `MagpieSafariExtension/` в корне,
встраивается в `Magpie.app/Contents/PlugIns/`). Дизайн — Cape, кадры 09a/09b.
- **Правый клик** по картинке → «Save Image to Magpie» с подменю коллекций
  (Recent — последние 2, Unsorted, все коллекции, «New Collection…»); по странице —
  «Save Page to Magpie», по ссылке — «Save Link to Magpie» (в последнюю коллекцию).
- **Тост** внизу страницы (content script, closed shadow DOM): «Saved to X»,
  «Tagging…» → «Tagged: …», кнопки Undo (в корзину) и Open in Magpie.
- **Кнопка в тулбаре** (popup): картинки страницы сеткой с мультивыбором,
  выбор библиотеки/коллекции, тумблеры Keep the page link / Auto-tag, «Save N images».
- JS (`background.js`) сам качает байты картинки (с куками браузера) и шлёт base64;
  иначе — URL, и приложение скачивает его с Referer.
- **Связь**: JS → `POST http://127.0.0.1:4320/ext` (`BrowserExtensionBridge.swift`,
  переиспользует `MCPHTTPServer` и `MCPLibraryService`). Защита: только loopback,
  обязательный заголовок `X-Magpie-Extension: 1`, Origin веб-страниц отклоняется,
  CORS-preflight отвечает только `safari-web-extension://`. Работает независимо от
  MCP-тумблера; свой тумблер — Settings → General → Safari Extension
  (`safariExtensionEnabled`, по умолчанию вкл.) + кнопка «Enable in Safari…».
- Нативный код расширения (`SafariWebExtensionHandler.swift`) только запускает
  Magpie, если он не открыт (`launchApp` через `sendNativeMessage`).
- ⚠️ Safari грузит только **песочные** расширения: в release.yml расширение
  подписывается отдельно со своими entitlements (не `--deep`). Ad-hoc подпись =
  «неподписанное» для Safari → нужно Safari → Develop → **Allow Unsigned
  Extensions** (сбрасывается при перезапуске Safari). С Developer ID — не нужно.

---

## 3. Roadmap (приоритеты MVP → дальше)

### MVP (для выкладки на GitHub)
- [x] Библиотека с типами: изображения, видео, гифки, ссылки, сниппеты
- [x] Цветовой фильтр, поиск, сортировка
- [x] Detail view с промптами, заметками, тегами
- [x] Типы skill и mcpServer
- [x] Projects + экспорт context pack
- [x] CI: GitHub Actions собирает приложение на каждый push (`.github/workflows/build.yml`)
- [ ] README.md для GitHub (скриншоты, описание, сборка)
- [ ] Иконка приложения и финальный полиш

### После MVP
- [x] Many-to-many: ассет в нескольких коллекциях — **реализовано**. Источник
      правды — `AssetItem.collectionNames: [String]`; `collectionName` оставлен как
      «первичная» коллекция (= первая) для обратной совместимости и архивов.
      Хелперы на модели: `inCollection`, `addToCollection`, `removeFromCollection`,
      `toggleCollection`, `setCollections`, `isUnassigned`. Бэкфилл старых данных —
      `migrateToMultiCollections()` (onAppear, идемпотентно). Инспектор —
      мультивыбор чипами (`ChipAssignSection` теперь на `[String]`), контекст-меню
      «Add to Collection» — тоггл с галочками.
- [x] Canvas-доска внутри проекта (мудборд, как Milanote) — **реализовано
      по фазам 1–9 из `SPACE_BOARD_SPEC.md`** (см. раздел «Доски» ниже).
      На будущее: снапы/направляющие, захват детей фреймом, lightweight-миграция БД
- [x] Подключение AI-провайдеров (окно настроек: API-ключи в Keychain, Test
      connection, CLI-агенты) — см. раздел «Настройки». Осталось подключить сами
      фичи к ключам:
- [x] AI-фичи поверх подключённых провайдеров — **реализовано**: «Generate
      variation» (`AIClient.generateVariation`), AI-бриф для экспорта
      (`ExportGoalSheet` → `AIClient.chat`) и **vision auto-tag**
      (`AIClient.suggestTags` смотрит на саму картинку; `InspectorView.autoTag`
      использует его, при отсутствии провайдера — фолбэк на слова из названия/промпта).
- [x] Импорт скиллов/MCP-конфигов из `~/.claude/` — **реализовано**
      (`ClaudeImporter.swift`): сканирует `~/.claude/skills/<slug>/SKILL.md` и
      `mcpServers` из `~/.claude.json` (глобальные + по проектам), добавляет как
      ассеты skill/mcpServer, пропуская уже имеющиеся. Кнопка в Settings → General.
- [x] Экспорт прямо в git-репозиторий — **реализовано** (`GitExporter.swift`):
      тумблер в `ExportGoalSheet` запускает `git init` + первый коммит в папке пака
      (использует git-identity пользователя, иначе нейтральный фолбэк). На будущее: `gh repo create`.
- [ ] Шаблоны проектов («лендинг», «телеграм-бот» — преднаполненные паки)
- [ ] Quick Look (Space), Spotlight-индексация
- [x] Виртуализированная masonry-сетка «единый стол» — **сетка по умолчанию для всех**,
      старая удалена; замеры и оставшиеся идеи — в `VIRTUAL_MASONRY_SPEC.md`
- [ ] Умные предложения коллекций (группировка Unsorted, «подходит к коллекции») —
      спецификация в `SMART_COLLECTIONS_SPEC.md`, дизайн — Cape, кадр 11

### Идеи (бэклог)
- Версионирование промптов; история изменений
- Шаринг паков между пользователями (экспорт/импорт .magpiepack)
- Горячая клавиша глобального «быстрого сохранения» из любого приложения
- Браузерное расширение: Safari — **сделано**; Chrome/Firefox — тот же JS почти без
  изменений (мост уже принимает `chrome-extension://` / `moz-extension://`)

---

## 4. Технические правила

- **macOS 14+, SwiftUI + SwiftData**, проект собирается с `-default-isolation=MainActor`
  (Swift 5 mode + upcoming features) — не использовать `Task.detached` с не-Sendable
  типами без необходимости
- **App Sandbox ОТКЛЮЧЁН** (`ENABLE_APP_SANDBOX = NO`, `Magpie.entitlements`).
  Осознанное решение: нужно детектить/запускать внешние CLI-агенты (`Process`) и
  читать их конфиги. Несовместимо с Mac App Store, но ок для GitHub/DMG. Следствие:
  у приложения полный доступ к файлам/процессам — обращаться с этим аккуратно
  (запуск CLI и т.п. — только по действию пользователя, команды из фикс-списка).
- Сборка (из корня репозитория, где лежит `Magpie.xcodeproj`):
  `xcodebuild -project Magpie.xcodeproj -scheme Magpie -destination 'platform=macOS' build`
- **Нет Мака под рукой? Проверяй сборку через CI**: любой push в ветку запускает
  GitHub Actions (`.github/workflows/build.yml`, раннер `macos-26`) и собирает проект.
  Зелёная галочка = компилируется. Это основной способ верификации без Mac.
- Xcode-проект использует FileSystemSynchronized groups — новые .swift-файлы в
  `Magpie/` подхватываются автоматически
- Тамбнейлы до 2048 px `ImageCache` после декода перерисовывает вне главного потока
  в BGRA и цветовое пространство окна (`displayReady`, `displayColorSpace`): иначе CA
  конвертировал каждую картинку на главном потоке при первом показе (~17 мс/кадр)
- Для сетки — только кешированные тамбнейлы (`ImageCache`/`CachedImageView`), никогда не декодировать
  оригиналы; `CachedImageView` отслеживает `loadedPath` (фикс залипания превью — не ломать)
- Дизайн: светлая тема — белый/бумажный фон, чёрная капсула активного таба;
  тёмная — нейтральный графит (НЕ синий/teal); скругления карточек 12, панелей 16
- **Тема — единый источник правды** (`Theme.swift`): выбор System/Light/Dark хранится
  только в `ThemeStore.shared.mode` (ключ `themeMode`; старый `isDarkMode` читается
  один раз для миграции и больше не пишется). Корень окна и каждый sheet —
  `.magpieColorScheme()`. Все вью читают тему ТОЛЬКО из `@Environment(\.colorScheme)`,
  никаких `@AppStorage("isDarkMode")` и `.environment(\.colorScheme, .dark)`.
  Все экраны (настройки, инспектор, просмотр, меню, доски) следуют теме — цвета
  через адаптивную палитру: `MagpieTheme.fg(opacity)`, `.gray(white)`,
  `.adaptive(light:dark:)`, `.panel`, `viewer*`. Белый оставляем только поверх
  картинок/акцента; скримы и тени — чёрные в обеих темах.
- **Переключатели — только Aqua** (`GlassToggle` в `SettingsView.swift`): вкл. —
  синий гель `AquaGel`, выкл. — вдавленный серый жёлоб, ручка — белая «жемчужина».
  Для `Toggle` с подписью — `.toggleStyle(.aqua)` / `.aquaCompact`. Никаких `.switch`.
- **Дизайн-система «Golden Gate × Aqua»** (макет — Cape → Magpie → страница «Golden Gate × Aqua»;
  код — `AquaKit.swift` + `AquaGel`/`AquaSecondary` в `ContentView.swift`). Скелет Golden Gate
  (macOS 27: сайдбар до края окна, настоящий тулбар, спокойные плоские поверхности, радиусы
  6 поля · 9 меню · 10 группы · 12 карточки · 16 окна), материалы Aqua — ТОЛЬКО на контролах:
  - главное действие — синий гель `AquaGel` (`GelPillButton`, `.sheetPrimaryFace`, 1–2 на экран);
  - второстепенное — линза `AquaSecondary` + `.aquaSecondaryInk()` (`GhostPillButton`, Cancel, «+ New …»);
  - выбранное — вдавленный серый `AquaPressed`, НЕ синий (сегменты, провайдер, открытая кнопка View);
  - поля ввода — `AquaFieldBezel` / `.aquaField(focused:)` / `.aquaSearchField`, `SheetFieldBackground`;
  - `AquaSegmented` (за ним `GlassSegmented`, `ViewPanelSegments`), `AquaPopUpLabel` (серый торец,
    не синий — решение владельца), `AquaStepper`, `AquaBead` (цвета), `AquaLED` (`StatusPill`),
    `EtchedDivider`, `AquaGroupBox` (`SettingsGroup`), `AquaTrafficLights` (окно настроек);
  - синяя полоса `AquaHighlightBar` — только строки меню и сайдбар настроек (одобренное исключение).
  - диалоги — `.aquaSheet` (`AquaSheet.swift`), НЕ системный `.sheet`: лист выезжает из-под тулбара
    (верхние углы прямые, нижние 12), затемнение всегда во всё окно и только меняет прозрачность;
    тело — `.sheetCard()`, заголовок — `SheetHeader(title:subtitle:)`, подписи — `SheetFieldLabel`.
  - **по умолчанию — системный тулбар macOS** с нашими Aqua-контролами (решение владельца;
    своя полоса — запасной вариант, `-nativeToolbar NO`)
    (`sharedBackgroundVisibility(.hidden)`, macOS 26+).
    ОДИН тулбар и ОДИН инспектор на окно, объявлены в корне (`GalleryGridView`):
    `.magpieWindowToolbar(owner:)` + `WindowInspector`. Экраны (`MagpieToolbar(owner:)`)
    только публикуют свои слоты через preference; корень показывает слоты экрана
    сверху (`toolbarOwner`: board > detail > library) — сразу, даже пока закрытый
    экран ещё тает (уходящий вью SwiftUI больше не обновляет). Слоты →
    `.navigation`/`.principal`/`.automatic` (НЕ `.primaryAction` — на macOS он слева).
    Инспектор окна: просмотр — `InspectorView` (✕ у контента), доска — Library-панель;
    переключатель — в тулбаре самого инспектора (`windowInspectorToggle`).
    Попытки анимировать смену содержимого тулбара (фиксированный скелет + кроссфейд)
    владелец отклонил — смена мгновенная. Состояние
    открытия — в корне (`detailInspectorOpen`, `boardLibraryOpen`); добавление
    картинок на доску — через `BoardPanelBridge`. Экраны в этом режиме игнорируют
    safe area только сверху (колонку инспектора macOS считает safe area).
  Пинстрайпы/брашед-метал за контентом не использовать. Следующий этап: просмотр ассета,
  инспектор (поля/чипы), доски.
- **Тени — только шкала `.elevation(.low|.mid|.high)`** (`Theme.swift`), никаких
  ad-hoc `.shadow`. В светлой теме тени очень слабые. Меню и панели с обводкой —
  без тени (инспектор, контекст-меню). Исключения: тень для читаемости текста
  поверх картинок и 1px белый блик на стеклянных кнопках.
- Все строки UI на английском; комментарии в коде на английском
- Владелец проекта — не разработчик: объясняй изменения простым языком, избегай жаргона

## 5. Структура файлов

`Magpie.xcodeproj` лежит в корне репозитория; исходники — в папке `Magpie/`.

```
Magpie/
├── MagpieApp.swift            — точка входа, ModelContainer (+ восстановление БД, зум-команды)
├── ContentView.swift            — корневой вью, тема (MagpieTheme), кривые анимации, UI-зум, AquaGel/AquaSecondary
├── AquaKit.swift                — контролы «Golden Gate × Aqua» (поля, сегменты, pop-up, степпер, LED, меню-подсветка)
├── AquaSheet.swift              — Aqua-диалоги (`.aquaSheet`): выезжают из-под нижнего края тулбара, затемнение, Esc; закрытие — `@Environment(\.sheetDismiss)`
├── AssetItem.swift              — SwiftData-модель ассета + AssetType
├── AssetCollection.swift        — SwiftData-модель коллекции (реальный объект)
├── NewCollectionSheet.swift     — диалог создания коллекции (название)
├── CollectionFolderCard.swift   — карточка коллекции: «веер» квадратных превью,
│                                   расходится при наведении (hover spread)
├── GalleryGridView.swift        — главный экран: тулбар, masonry, фильтры, импорт, контекст-меню
├── AssetCardView.swift          — карточка ассета (все типы)
├── AssetDetailView.swift        — полноэкранный просмотр + навигация
├── InspectorView.swift          — правая панель метаданных (промпт, теги, chips)
├── CachedImageView.swift        — async-загрузка изображений с кешем
├── CardLayerCanvas.swift        — карточки сетки как CALayer'ы (Core Animation): FLIP, ховер, клик
├── SoftShadow.swift            — тени для CA-слоёв готовой картинкой (просмотр, полёт)
├── HeroTransition.swift         — переход сетка ↔ просмотр (разлёт карточек + полёт картинки)
├── VirtualMasonryGrid.swift     — masonry-сетка библиотеки («единый стол»): пинч, FLIP,
│                                   анимация добавления/удаления (см. VIRTUAL_MASONRY_SPEC.md)
├── DebugSeed.swift              — только DEBUG/SCROLLBENCH: тестовая БД (`MAGPIE_STORE_DIR`) +
│                                   наполнение (`MAGPIE_SEED_ASSETS`) для замеров на большой библиотеке
├── FileManagerHelper.swift      — файлы, ImageCache, DominantColorExtractor
├── ColorIndex.swift             — 7 цветовых корзин, классификация, последовательная индексация
├── CustomContextMenu.swift      — правый клик: ловец + тёмное меню (AssetContextMenuView)
├── DustEffect/                  — эффект «рассыпаться в пыль»
│   ├── DustEffect.swift         — снимок карточки + Metal-оверлей (macOS-хост)
│   ├── DustFluidSimulation.swift — симуляция воздуха (из референса)
│   └── Shaders/                 — DustEffectShaders, DustFluidShaders, loki*.metal (из референса)
├── MicroAnimationButtonStyle.swift — стиль кнопок с микро-анимацией нажатия
├── ContextPackExporter.swift    — экспорт коллекции в build pack (двухуровневый бриф)
├── ExportGoalSheet.swift        — окно ввода цели проекта перед экспортом
├── SettingsView.swift           — модальное окно настроек (вкладки General/AI/CLI/About)
├── AIProvider.swift             — каталог AI-провайдеров (метаданные)
├── AIProviderStore.swift        — стор ключей/моделей + ProviderConnectionService (Test)
├── KeychainStore.swift          — безопасное хранение секретов в Keychain
├── DesignLanguage.swift         — «Design language» коллекции: генерация + окно
├── ClaudeCodeRunner.swift       — провайдер «Claude Code (subscription)»: вызовы через `claude -p`
├── CLIAgent.swift               — каталог CLI-агентов + детектор установки
├── AddWebLinkSheet.swift        — добавление ссылки
├── AddCodeSnippetSheet.swift    — добавление сниппета
├── AddMCPServerSheet.swift      — добавление MCP-сервера
├── AddSkillSheet.swift          — добавление скилла
├── AnimatedGifView.swift        — покадровое проигрывание GIF
├── VisualEffectView.swift       — обёртка NSVisualEffectView (блюр-материалы)
├── WebView.swift                — обёртка WKWebView для webLink
├── WebsiteScreenshotManager.swift — скриншоты веб-страниц (WebKit)
│
│   — Доски (Space / Board):
├── BoardModels.swift            — модели Board, BoardItem, enums, BoardItemSnapshot
├── BoardViewModel.swift         — состояние открытой доски (камера, инструмент, undo)
├── NewBoardSheet.swift          — диалог создания доски (название + описание)
├── BoardView.swift              — экран доски: топ-бар, тулбары, экспорт PNG, хоткеи
├── BoardCanvasView.swift        — холст: сетка, пан/зум, рендер элементов, рисование
├── BoardItemView.swift          — рендер элемента (image/note/text/shape/frame) + ресайз
├── BoardToolbar.swift           — левая панель инструментов + флайаут фигур
├── BoardSelectionToolbar.swift  — плавающая панель действий над выделенным элементом
├── BoardTextToolbar.swift       — панель форматирования текста/заметки
├── BoardLibraryPanel.swift      — правая панель выбора картинок (мультивыбор)
├── BoardExportView.swift        — статичный рендер доски для PNG-экспорта
│
│   — MCP-сервер (агенты подключаются к библиотеке):
├── MCPLibraryService.swift      — ядро: все операции над библиотекой (на ModelContext)
├── MCPHTTPServer.swift          — мини HTTP/1.1 на 127.0.0.1 (NWListener) + токен
├── MCPServer.swift              — JSON-RPC 2.0 / MCP: initialize, tools/list, tools/call
├── MCPServerManager.swift       — синглтон жизненного цикла (токен/порт/старт/стоп)
└── BrowserExtensionBridge.swift — мост для Safari-расширения (127.0.0.1:4320/ext)

MagpieSafariExtension/           — таргет Safari Web Extension (встраивается в app)
├── manifest.json, background.js — меню правого клика, сохранение, связь с app
├── content.js                   — тост на странице, список картинок, alt-текст
├── popup.html/.css/.js          — окно кнопки в тулбаре (выбор картинок)
└── SafariWebExtensionHandler.swift — нативная часть: запуск Magpie
```

CI: `.github/workflows/build.yml` — сборка на каждый push (раннер `macos-26`).

## 6. Релизы (DMG)

`.github/workflows/release.yml` собирает Release-сборку, пакует `.dmg` (оформленное
окно установщика с облаками — `dmg/make-dmg.sh` + `dmg/background.tiff` 1x/2x,
раскладка через Finder/AppleScript), **подписывает Developer ID** (Team
`SGWP227GBQ`, hardened runtime, изнутри наружу — расширение отдельно со своими
entitlements), **нотаризует DMG** через `notarytool` (App Store Connect API key) и
степлит тикет. Секреты репозитория: `MACOS_CERT_P12` (base64 .p12),
`MACOS_CERT_PASSWORD`, `APPLE_API_KEY_P8` (текст .p8), `APPLE_API_KEY_ID`,
`APPLE_API_ISSUER_ID`. Нет секрета сертификата → фолбэк на ad-hoc подпись. Публикует
GitHub Release **при пуше тега `v*`** (имя DMG и заголовок берутся из тега; текст
релиза — из секции `## [X.Y.Z]` в `CHANGELOG.md`). Процесс выпуска новой версии:

1. **Узнай реальную последнюю версию через УДАЛЁННЫЕ теги, а не локальные:**
   `git ls-remote --tags origin`. ⚠️ `git tag` показывает только локальные теги —
   они часто устаревшие (новые теги/релизы могли создать без тебя), и можно
   ошибочно выбрать уже занятый номер. (Реальный случай: локально максимум был
   `v0.1.3`, а на удалёнке уже жил выпущенный `v0.1.4` — следующая версия 0.1.5.)
2. Подними `MARKETING_VERSION` в `Magpie.xcodeproj/project.pbxproj` (четыре строки:
   Debug+Release у приложения и у `MagpieSafariExtension`) до новой версии.
3. Добавь секцию `## [X.Y.Z] — YYYY-MM-DD` в начало `CHANGELOG.md` (под `[Unreleased]`).
4. Закоммить, запушь `main`, затем `git tag vX.Y.Z && git push origin vX.Y.Z`.
5. Проверь сборку: `curl -s https://api.github.com/repos/kaanf/magpie/actions/runs?per_page=3`
   (поле `conclusion`) и релиз: `.../releases/latest` (ассет `.dmg`). `gh` НЕ установлен —
   используй GitHub API через curl (репозиторий публичный, токен не нужен для чтения).
