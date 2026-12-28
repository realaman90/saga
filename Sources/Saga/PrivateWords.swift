import Foundation

/// What browsers call a private window, in every language they come in.
///
/// The words are the browsers' own, from the translations of Chrome 159, Brave, Firefox and Safari 27 in
/// December 2026. What counts is the language of the browser, and that can be another one than Saga's.
enum PrivateWords {
  /// Whether the browser itself says it in the name of the window, as in "News - Google Chrome (Inkognito)"
  /// or "News — Privat surfning". The page chooses the first part of a name, so that never counts.
  static func end(_ title: String, browser: String?) -> Bool {
    let text = plain(title)
    if saysInBrackets(text, browser) { return true }
    let parts = parts(text[...], between: /[-‑–—|]\s/)
    let last = parts[parts.count - 1]
    if ends.contains(last) {
      // After Chrome's name it is what somebody called their profile.
      let own = plain(browser ?? "")
      // Firefox always writes something before it. Alone, it is the name of an ordinary page.
      guard parts.count > 1 else { return !own.contains("firefox") }
      return own.isEmpty || own.contains("firefox") || own.contains("safari")
        || !isBrowser(parts[parts.count - 2], browser)
    }
    // Safari can put it after a comma.
    if browser == "Safari", let said = text.split(whereSeparator: { ",،、，".contains($0) }).last,
      said.count < text.count, ends.contains(bare(said))
    {
      return true
    }
    // "Firefox Privat surfning" and "Navigation privée de Firefox". One language says it first.
    guard text.contains("firefox") else { return false }
    if parts.count == 2, ["firefox", "mozilla firefox"].contains(last) { return ends.contains(parts[0]) }
    let rest = last.replacing("mozilla", with: "").replacing("firefox", with: "")
    return last.contains("firefox") && ends.contains(bare(rest[...]))
  }

  /// A button or a field that only a private window has.
  static func isLabel(_ text: String) -> Bool {
    !text.isEmpty && text.utf16.count <= 160 && labels.contains(label(text))
  }

  /// The bar with bookmarks. Those have the names somebody gave them, "Private" too.
  static func isBookmarks(_ toolbar: String) -> Bool { bookmarks.contains(plain(toolbar)) }

  /// A button that opens a private window, in the languages that say "incognito" as English does. It is
  /// in ordinary windows too.
  static func opens(_ label: String) -> Bool {
    openers.contains(plain(label).replacing(/\s\([^()]*\)$/, with: ""))
  }

  /// Small letters, ordinary brackets, and without the signs nobody sees.
  private static func plain(_ text: String) -> String {
    if text.utf8.allSatisfy({ $0 < 0x80 }) {
      return text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    var seen = String.UnicodeScalarView()
    seen.append(contentsOf: text.unicodeScalars.lazy.filter { $0.properties.generalCategory != .format })
    return String(seen).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
      .split(whereSeparator: \.isWhitespace).joined(separator: " ")
  }

  /// "Inkognito (3)" says the same as "Inkognito".
  private static func label(_ text: String) -> String {
    let text = plain(text)
    guard text.contains(where: \.isNumber) else { return text }
    return plain(text.filter { !$0.isNumber }.replacing("()", with: ""))
  }

  /// Something in brackets at the end, with the browser's own name right before it. Chrome also says
  /// there that an update is waiting, and in Russian how somebody called their profile.
  private static func saysInBrackets(_ text: String, _ browser: String?) -> Bool {
    var head = text[...]
    var found = Set<String>()
    while let last = head.last, last == ")" || last == "]" {
      let first: Character = last == ")" ? "(" : "["
      var depth = 0
      guard
        let open = head.indices.reversed().first(where: {
          depth += head[$0] == last ? 1 : head[$0] == first ? -1 : 0
          return depth == 0
        })
      else { break }
      found.insert(bare(head[head.index(after: open)...].dropLast()))
      head = head[..<open]
      while let last = head.last, last.isWhitespace || "“”„".contains(last) { head.removeLast() }
    }
    guard !found.isEmpty else { return false }
    // "Google Chrome: Anna (Privat)" is somebody's own name for their profile.
    let name = parts(head, between: /[-‑–—|:]\s/).last ?? ""
    if joined.contains(where: name.hasSuffix) { return !found.isDisjoint(with: chromeSays) }
    guard isBrowser(name, browser) else { return false }
    return !found.isDisjoint(with: chromeSays)
      || !name.contains("chrom") && !found.isDisjoint(with: othersSay)
  }

  private static func isBrowser(_ name: String, _ browser: String?) -> Bool {
    if names.contains(name) { return true }
    let own = plain(browser ?? "")
    return name.count > 2 && (own == name || own.hasPrefix(name + " "))
  }

  private static func parts(_ text: Substring, between dash: Regex<Substring>) -> [String] {
    text.split(separator: dash, omittingEmptySubsequences: false).map(bare)
  }

  private static func bare(_ text: Substring) -> String {
    text.trimmingCharacters(in: around)
  }
  private static let around = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "()[]“”„\"«»‹›「」『』.․"))

  private static func words(_ text: String, _ change: (String) -> String) -> Set<String> {
    Set(text.split(separator: "|").map { change(String($0)) })
  }

  /// Chrome's name for itself and its test versions, and what its relatives are called.
  private static let names = words(
    """
    chrome|chromium|brave|microsoft edge|opera|vivaldi|arc|\
    betaversjon av google chrome|chrome canary|chrome 베타|delovna različica google chroma|google chrome|\
    google chrome beta|google chrome beta versija|google chrome beta 版|google chrome bèta|\
    google chrome béta|google chrome bêta|google chrome canary|google chrome canary 版|google chrome dev|\
    google chrome dành cho nhà phát triển|google chrome for udviklere|google chrome for utviklere|\
    google chrome izstrādātāju versija|google chrome per gli sviluppatori|google chrome phiên bản beta|\
    google chrome pour les développeurs|google chrome ya wasanidi programu|google chrome бета|\
    google chrome для разработчиков|google chrome בגרסת canary|google chrome בגרסת ביטא|\
    google chrome בגרסת פיתוח|google chrome بی ٹا|google chrome कॅनरी|google chrome कैनरी|\
    google chrome डेवलपर|google chrome डेव्हलपर|google chrome बीटा|google chrome বিটা|google chrome બીટા|\
    google chrome பீட்டா|google chrome బీటా|google chrome ബീറ്റ|google chrome เบต้า|\
    google chrome ቅድመ-ይሁንታ|google chrome ግንባታ|google chrome 开发者版|google chrome 测试版|google chrome 開發人員版|\
    google chrome'i beetaversioon|toleo la beta la google chrome|toleo la jaribio la google chrome|\
    versión beta de google chrome|versión para desarrolladores de google chrome|\
    бета-версія google chrome|версія google chrome для розробників|програмерска верзија google chrome-а|\
    إصدار قناة مطوري البرامج من google chrome|الإصدار التجريبي من google chrome|개발자용 chrome
    """
  ) { bare(plain($0)[...]) }
  /// In Slovenian no dash comes before them.
  private static let joined = [" različica beta google chroma", " različica google chroma za razvijalce"]

  private static let chromeSays = words(
    """
    aislada|aislado|anonimni način|anonimno|anonym|anonymní režim|aïllada|einangrað|eristetty|geïsoleer|\
    geïsoleerd|gizli mod|hali fiche|huru|i izoluar|illado|in incognito|incognito|incògnit|incógnito|\
    inkognito|inkognito režīms|inkognitó mód|isolado|isolata|isolated|isolatuta|isoleeritud|isolerat|\
    isoleret|isolert|isoliert|isolé|izolată|izolirani način|izolirano|izoliuota|izolovano|izolované|\
    izolováno|izolyatsiyalangan|izolált|izolēts|i̇zolə edilmiş|modo anônimo|modo isolado|\
    navegação anónima|navigation privée|okuhlukanisiwe|samaran|terasing|terisolasi|\
    tryb przeglądania prywatnego|tách biệt|yalıtılmış|ynysig|ανώνυμη περιήγηση|απομονωμένο|\
    анонімний перегляд|без архивирања|изолиран режим|изолировано|изоловано|инкогнито|окчундатылган|оқшау|\
    тусгаарласан|ізаляваны рэжым|ізольовано|մեկուսացված|גלישה בסתר|מבודד|التصفح المتخفي|الگ تھلگ|مجزا|\
    ناشناس|نافذة تصفّح معزول|پوشیدگی|अलिप्त|आइसोलेटेड|गुप्त|আইচ’লেটেড|আইসোলেটেড|ছদ্মবেশী|ਆਇਸੋਲੇਟਿਡ|\
    આઇસોલેટેડ|છૂપી|ଆଇସୋଲେଟେଡ|ஐசோலேட்டட்|மறைநிலை|అజ్ఞాతంగా|ఐసోలేటెడ్|ಅದೃಶ್ಯ|ಐಸೋಲೆಟೆಡ್|ആള്മാറാട്ടം|\
    ഐസൊലേറ്റഡ്|හුදකලා කළ|แยก|โหมดไม่ระบุตัวตน|ແຍກ|သီးခြားခွဲထားသည်|იზოლირებული|ማንነትን የማያሳውቅ|ተገልሏል|\
    ដាច់ដោយឡែក|ẩn danh|アイソレート|シークレット モード|已隔離|无痕|無痕模式|隔离|隔離|분리됨|시크릿 모드
    """
  ) { bare(plain($0)[...]) }

  /// Brave's, and for its relatives the short ones of Safari. Somebody's profile in Chrome can be called
  /// that too.
  private static let othersSay = words(
    """
    anhysbys|anonymné okno|anonymní|brez beleženja zgodovine|ezkutua|faragha|gizli|huliðsgluggi|\
    i-incognito|kişisel|maxfiy|mod privat|navegació privada|navegación privada|navegação privada|\
    peribadi|pribadi|pribado|privaatne|privada|privado|privat|privata|private|privatno|privato|privát|\
    privé|privée|prywatne|prywatny|riêng tư|soukomé|sulit|súkromný|yksityinen|zasebno|özel|ιδιωτική|\
    ιδιωτικό|жашыруун|жеке|нууцлалтай|поверителен|приватне|приватно|приватное|частный доступ|інкогніта|\
    ինկոգնիտո|פרטי|خاص|خصوصی|गोपनीय|निजी|प्राइवेट|ইনক’গনিট’|ਪ੍ਰਾਈਵੇਟ|ખાનગી|ଇନ୍କଗ୍ନିଟୋ|ಖಾಸಗಿ|පෞද්ගලික|\
    ส่วนตัว|პირადი|የግል|ឯកជន|プライベート|无痕浏览|私密瀏覽|개인정보 보호|시크릿
    """
  ) { bare(plain($0)[...]) }

  /// Firefox's and Safari's. They come last, or alone when there is no page.
  private static let ends = words(
    """
    בגלישה פרטית|\
    anonymné prezeranie|anonymní procházení|anonymní prohlížení|brabhsadh prìobhaideach|duyệt riêng tư|\
    duyệt web riêng tư|gizli gezinti|huliðsvafur|ichinan okem pa k'amaya'l|kundaha ñemi|meramban privat|\
    merdeiñ prevez|modus privat|məxfi səyahət|nabigatze pribatua|navegacion privada|navegació privada|\
    navegación privada|navegaçion privâ|navegação privada|navegação privativa|navigare privată|\
    navigation private|navigation privée|navigation privée de|navigatzione privada|navigazion privade|\
    navigazione anonima|navigazione privata|pelayaran peribadi|penelusuran pribadi|penjelajahan pribadi|\
    pori preifat|privaatne veebilehitsemine|privat browser|privat browsing|privat nettlesing|\
    privat surfning|privata retumo|private browsing|privater modus|privates surfen|privatno pregledanje|\
    privatno pregledavanje|privatno pretraživanje|priveenavigaasje|privát böngészés|privémodus|\
    privénavigatie|privātā pārlūkošana|priwatny modus|przeglądanie prywatne|shfletim privat|\
    súkromné prehliadanie|tryb prywatny|tunigin tusligt|yksityinen selaus|zasebno brskanje|özel dolaşma|\
    ιδιωτική περιήγηση|жекелік шолу|поверително сърфиране|приватний перегляд|приватно прегледање|\
    приватный просмотр|прыватнае агляданне|тамошобинии махфӣ|тамошобинии хусусӣ|частный доступ|\
    գաղտնի դիտարկում|גלישה פרטית|التصفح الخاص|تصفح خاص|مرور ناشناس|نجی براؤزنگ|گشتن سیخومی|\
    गोपनीय ब्राउज़िंग|निजी ब्राउज़िंग|ব্যক্তিগত ব্রাউজিং|ਪ੍ਰਾਈਵੇਟ ਬਰਾਊਜ਼ਿੰਗ|అంతరంగిక విహరణ|\
    ఆంతరంగిక విహారణ|സ്വകാര്യ തിരച്ചിൽ|පෞද්. පිරික්සුම|පෞද්ගලික පිරික්සුම|การท่องเว็บแบบส่วนตัว|\
    การเรียกดูแบบส่วนตัว|ท่องเว็บแบบส่วนตัว|ການທ່ອງເວັບແບບສ່ວນຕົວ|პირადი თვალიერება|ᱯᱨᱟᱭᱣᱮᱴ ᱵᱽᱨᱟᱣᱩᱡᱤᱝ|\
    プライベートブラウジング|プライベートブラウズ|无痕浏览|私密瀏覽|隐私浏览|隱私瀏覽模式|개인정보 보호 브라우징|사생활 보호 모드
    """
  ) { bare(plain($0)[...]) }

  /// The button of Chrome, with one window or more, the one of Firefox, and the search field of Safari.
  private static let labels = words(
    """
    a navegação privada está bloqueada|a privát böngészés zárolva van|anonimni način|anonimno|\
    anonymné prezeranie|anonymné prezeranie je zamknuté|anonymní|anonymní procházení|anonymní prohlížení|\
    anonymní prohlížení je zamknuté|anonymní režim|anônima|anônimas|atidarytas inkognito langas|\
    atidaryti inkognito langai|atidaryto inkognito lango|atidarytų inkognito langų|\
    atvērti inkognito režīma logi|atvērts inkognito režīma logs|avatud inkognito akent|\
    avointa incognito-ikkunaa|açık gizli pencere|bidang pencarian cerdas di jendela pribadi|\
    brabhsadh prìobhaideach|camp de cerca intel·ligent en una finestra privada|\
    campo de busca inteligente em uma janela com navegação privada|\
    campo de búsqueda inteligente en una ventana privada|\
    campo de pesquisa inteligente numa janela privada|campo di ricerca smart in una finestra privata|\
    champ de recherche intelligente dans une fenêtre privée|con navegación privada|\
    câmpul inteligent de căutare, într-o fereastră privată|cửa sổ ẩn danh đang mở|\
    de ferestre incognito deschise|de privémodus is vergrendeld|dirisha fiche|duyệt riêng tư|\
    duyệt riêng tư được khóa|duyệt web riêng tư|dynamické vyhledávací pole v anonymním okně|\
    dynamické vyhľadávacie pole v anonymnom okne|esplorazion privade|\
    fenêtre de navigation privée ouverte|fenêtres de navigation privée ouvertes|\
    ferestre incognito deschise|finestre incognito aperte|finestres d'incògnit obertes|\
    geopende incognitovensters|gizli gezinti|gizli gezinti bilgileri|gizli mod|hollësi shfletimi privat|\
    huliðsvafur|ichinan okem|ichinan okem pa k'amaya'l|in incognito|incognito|incògnit|incógnito|\
    info perambanan pribadi|informace o anonymním prohlížení|informacije o privatnom pregledavanju|\
    informacije o zasebnem brskanju|informacije priwatnego modusa|informacije priwatneho modusa|\
    informació de navegació privada|información de navegación privada|\
    información sobre la navegación privada|información sobre navegación privada|\
    informacje o trybie prywatnym|informationen zum privaten modus|informationes re navigation private|\
    informations sur la navigation privée|informatziones in contu de sa navigatzione privada|\
    informazioni sulla navigazione anonima|informação da navegação privada|\
    informações de navegação privativa|informații navigare privată|informo pri privata retumo|\
    informácie o súkromnom prehliadaní|informācija par privāto pārlūkošanu|inkognito|inkognito režimas|\
    inkognitó|inkognitó mód|inteligentne pole wyszukiwania w oknie prywatnym|\
    intelligens keresési mező egy privát ablakban|intelligentes suchfeld in einem privaten fenster|\
    janela anônima aberta|janelas anônimas abertas|janelas de navegação anónima abertas|\
    jendela samaran terbuka|kichupo fiche|kundaha ñemi|kundaha ñemigua|\
    la navegación privada está bloqueada|la navigation privée est verrouillée|\
    la navigazione privata è bloccata|madirisha fiche|manylion pori preifat|marandu kundaha ñemigua|\
    medan carian pintar dalam tetingkap peribadi|megnyitott inkognitó ablak|meramban privat|\
    merdeiñ prevez|modo anônimo|modus privat|məxfi səyahət|məxfi səyahət məlumatı|\
    na nakabukas na incognito window|nabigatze pribatua|nabigatze pribatuaren informazioa|\
    nakabukas na incognito window|navegacion privada|navegació privada|navegació privada bloquejada|\
    navegación privada|navegación privada bloqueada|navegaçion privâ|navegação anónima|navegação privada|\
    navegação privada bloqueada|navegação privativa|navigare privată|navigarea privată este blocată|\
    navigation private|navigation privée|navigation privée verrouillée|navigatzione privada|\
    navigazion privade|navigazione anonima|navigazione privata|odprta anonimna okna|odprti anonimni okni|\
    odprtih anonimnih oken|odprto anonimno okno|offene inkognitofenster|oop incognito-vensters|\
    open incognito windows|otevřená anonymní okna|otevřeného anonymního okna|otevřených anonymních oken|\
    otvorena anonimna prozora|otvoreni anonimni prozor|otvorenih anonimnih prozora|\
    otvorené okná inkognito|otvorených okien inkognito|otwarte okna incognito|otwartego okna incognito|\
    otwartych okien incognito|pametno iskalno polje v zasebnem oknu|\
    pametno polje za pretraživanje u privatnom prozoru|pelayaran peribadi|pelayaran peribadi dikunci|\
    penelusuran pribadi|penelusuran pribadi dikunci|penjelajahan pribadi|pori preifat|\
    pribadong pag-browse|privaatne veebilehitsemine|privat browser|privat browser er låst|\
    privat browsing|privat browsing-info|privat nettlesing|privat nettlesing er låst|\
    privat nettlesingsinformasjon|privat surfinformation|privat surfning|privat surfning är låst|\
    privata retumo|private browsing|private browsing info|private browsing is locked|privater modus|\
    privates surfen|privatno je pretraživanje zaključano|privatno pregledanje|privatno pregledavanje|\
    privatno pretraživanje|privatusis naršymas|priveenavigaasje|priveenavigaasje-ynfo|privát böngészés|\
    privát böngészés információi|privémodus|privénavigatie|privénavigatie-info|privātā pārlūkošana|\
    priwatny modus|prywatne przeglōndanie|przeglądanie prywatne|przeglądanie prywatne jest zablokowane|\
    rutzijol ichinan okem pa k'amaya'l|samaran|shfletim privat|slim zoekveld in een privévenster|\
    smart search field in a private window|smart sökfält i ett privat fönster|\
    smart søgefelt i et privat vindue|smart søkefelt i et privat vindu|súkromné prehliadanie|\
    tetingkap inkognito terbuka|thông tin duyệt web riêng tư|titouroù diwar-benn ar merdeiñ prevez|\
    tryb prywatny|trường tìm kiếm thông minh trong một cửa sổ riêng tư|tunigin tusligt|\
    umefungua madirisha fiche|upplýsingar um huliðsvafur|ventanas de incógnito abierta|\
    ventanas de incógnito abiertas|yksityinen selaus|yksityinen selaus on lukittu|\
    yksityisen selauksen tiedot|zasebno brskanje|zasebno brskanje je zaklenjeno|\
    älykäs hakukenttä yksityisessä ikkunassa|åbent inkognitovindue|åbne inkognitovinduer|\
    åpne inkognitovinduer|ñeikundaha ñemi|öppna inkognitofönster|özel bir pencerede akıllı arama alanı|\
    özel dolaşma|özel dolaşma kilitli|ανοικτά παράθυρα για ανώνυμη περιήγηση|ανώνυμη περιήγηση|\
    η ιδιωτική περιήγηση είναι κλειδωμένη|ιδιωτική περιήγηση|\
    πεδίο έξυπνης αναζήτησης σε ιδιωτικό παράθυρο|πληροφορίες ιδιωτικής περιήγησης|анонімний перегляд|\
    без архивирања|вікна в режимі анонімного перегляду|вікно в режимі анонімного перегляду|\
    вікон у режимі анонімного перегляду|жекелік шолу|жекелік шолу туралы ақпарат|инкогнито|\
    информация о приватном просмотре|маълумот дар бораи тамошобинии хусусӣ|окна в режиме инкогнито|\
    окно в режиме инкогнито|окон в режиме инкогнито|отворен прозор без архивирања|\
    отворена прозора без архивирања|отворени прозореца в режим „инкогнито“|\
    отворених прозора без архивирања|поверително разглеждане|поверително сърфиране|\
    подаци о приватном прегледању|поле динамічного пошуку у приватному вікні|\
    поле смарт-поиска в частном окне|приватний перегляд|приватний перегляд замкнено|приватно прегледање|\
    приватный просмотр|прыватнае агляданне|тамошобинии махфӣ|тамошобинии хусусӣ|частный доступ|\
    частный доступ заблокирован|інфармацыя аб прыватным агляданні|інформація про приватний перегляд|\
    գաղտնի դիտարկման տեղեկություն|գաղտնի դիտարկում|אנונימי|בגלישה פרטית|גלישה פרטית|\
    חלונות אנונימיים פתוחים|מידע על גלישה פרטית|מצב ״גלישה פרטית״ נעול|שדה חיפוש חכם בחלון פרטי|\
    اطلاعات مرور ناشناس|التصفح الخاص|التصفح الخاص مقفل|التصفح المتخفي|تصفح خاص|حالت ناشناس|\
    حقل البحث الذكي في نافذة خاصة|دووسمندیا گشتن سیخومی|مرور ناشناس|معلومات التصفح الخاص|ناشناس|\
    نافذة للتصفُّح المتخفي|نافذة مفتوحة للتصفُّح المتخفي|نافذة واحدة للتصفُّح المتخفي|\
    نافذةً مفتوحة للتصفُّح المتخفي|نافذتان للتصفُّح المتخفي|نافذتان مفتوحتان للتصفُّح المتخفي|\
    نجی براؤزنگ|نوافذ للتصفُّح المتخفي|نوافذ مفتوحة للتصفُّح المتخفي|پنجره ناشناس باز|پوشیدگی|\
    کھلی ہوئی پوشیدگی ونڈوز|گشتن سیخومی|गुप्त|गुप्त विंडो|गुप्त विंडो उघड्या आहेत|गुप्त विंडो को खोलें|\
    गुप्त विंडो खोलें|गोपनीय ब्राउज़िंग|गोपनीय ब्राउज़िंग लॉक है|गोपनीय विंडो में स्मार्ट खोज फ़ील्ड|\
    निजि ब्राउजिं|निजी ब्राउजिङ्ग|ছদ্মবেশী|ছদ্মবেশী মোড|ছদ্মবেশী মোডে টি উইন্ডো খোলা আছে|\
    ব্যক্তিগত ব্রাউজিং|ਪ੍ਰਾਈਵੇਟ ਬਰਾਊਜ਼ਿੰਗ|ਪ੍ਰਾਈਵੇਟ ਬਰਾਊਜ਼ਿੰਗ ਦੀ ਜਾਣਕਾਰੀ|છૂપી|છૂપી વિન્ડો ખોલો|છૂપો મોડ|\
    திறந்துள்ள மறைநிலைச் சாளரங்கள்:|மறைநிலை|மறைநிலைச் சாளரங்கள்|மறைநிலைச் சாளரம்|అంతరంగిక విహరణ|\
    అంతరంగిక విహారణ|అజ్ఞాత మోడ్|అజ్ఞాతం|ఆంతరంగిక విహారణ|తెరిచి ఉన్న అజ్ఞాత విండోలు|ಅಜ್ಞಾತ|\
    ಅಜ್ಞಾತ ವಿಂಡೋಗಳನ್ನು ತೆರೆಯಿರಿ|ಅದೃಶ್ಯ|അദൃശ്യ മോഡ്|അദൃശ്യ വിൻഡോകൾ തുറന്നിരിക്കുന്നു|ആള്മാറാട്ടം|\
    സ്വകാര്യ തിരച്ചിൽ|පෞද්. පිරික්සුම|පෞද්ගලික පිරික්සුම|පෞද්ගලික පිරික්සුම් තොරතුරු|\
    การท่องเว็บแบบส่วนตัว|การท่องเว็บแบบส่วนตัวถูกล็อคอยู่|การเรียกดูแบบส่วนตัว|\
    ช่องค้นหาอัจฉริยะในหน้าต่างส่วนตัว|ท่องเว็บแบบส่วนตัว|ท่องเว็บแบบส่วนตัวเรื่อง|\
    หน้าต่างที่ไม่ระบุตัวตนเปิดอยู่ หน้า|โหมดไม่ระบุตัวตน|ไม่ระบุตัวตน|ການທ່ອງເວັບແບບສ່ວນຕົວ|\
    პირადი დათვალიერების მონაცემები|პირადი თვალიერება|პირადი ფანჯარა|ማንነት የማያሳውቅ|ክፍት ማንነት የማያሳውቁ መስኮቶች|\
    ᱯᱨᱟᱭᱣᱮᱴ ᱵᱽᱨᱟᱣᱩᱡᱤᱝ|ᱱᱤᱡᱮᱨᱟᱜ ᱵᱽᱨᱟᱣᱡᱤᱝ|ẩn danh|„privates surfen“ ist gesperrt|„инкогнито“|シークレット|\
    シークレット モード|プライベートウインドウのスマート検索フィールド|プライベートブラウジング|プライベートブラウジング情報|プライベートブラウズ|プライベートブラウズはロックされています|\
    个已打开的无痕式窗口|已開啟 個無痕視窗|无痕模式|无痕模式（已打开 个窗口）|无痕浏览|无痕浏览已锁定|无痕浏览窗口中的智能搜索栏|無痕模式|無痕視窗|私密瀏覽|私密瀏覽已鎖定|\
    私密視窗中的智慧型搜尋欄位|開いているシークレット ウィンドウ 個|隐私浏览|隐私浏览信息|隱私瀏覽|隱私瀏覽模式|隱私瀏覽資訊|개인정보 보호 브라우징|개인정보 보호 브라우징이 잠겨 있음|\
    개인정보 보호 윈도우에서 스마트 검색 필드|사생활 보호 모드|사생활 보호 모드 정보|시크릿 모드|시크릿 모드(창 개)|열려 있는 시크릿 창 개
    """, label)

  private static let openers: Set<String> = [
    "uusi incognito-ikkuna", "avaa incognito-ikkuna", "nuova finestra incognito",
    "nuova finestra di navigazione in incognito", "apri finestra incognito", "nowe okno incognito",
    "otwórz okno incognito", "fereastră incognito nouă", "fereastră nouă incognito",
    "deschide o fereastră incognito", "nuwe incognito-venster", "bagong incognito window",
    "magbukas ng incognito window", "open incognito window", "open a new private browsing window",
    "bagong private window", "magbukas ng panibagong private browsing window",
  ]

  private static let bookmarks = words(
    """
    a ta´a ini noo´o|adreces d'interès|adreces d'interés|adresynas|adresyno juosta|\
    afeggag n tecraḍ n yisebtar|alamabuk|alamisho|alatna traka zabilješki|bar alatan tandabuku|\
    bar offer nodau tudalen|barra de favoritos|barra de ferramentas dos marcadores|\
    barra de ferramientas de marcapachinas|barra de herramientas de marcadores|barra de is sinnalibros|\
    barra de les adreces d'interès|barra de les adreces d'interés|barra de los marcadores|\
    barra de marcadores|barra de marcapaginas|barra dei segnalibri|barra leabharmharc|barra personala|\
    barre personnelle|barrenn ostilhoù ar sinedoù|bară de marcaje|bilah alat markah|bladwijzers|\
    bladwijzerwerkbalk|blêdwizerarkbalke|blêdwizers|boekmerke|bogmærkelinje|bogmærker|bokmerke|\
    bokmerkelinje|bokmerker|bokmärken|bokmärkesfältet|bookmark|bookmark toolbar|bookmarks|bookmarks bar|\
    bookmarks toolbar|buikmerks|buikmerks toolbaur|bàr nan comharran-lìn|bókamerki|bókamerkjastika|\
    comharran-lìn|cytańske znamjenja|dấu trang|faqerojtës|favoris|favorites|favorites bar|favoritos|\
    gintic me alama buk|grāmatzīme|grāmatzīmes|grāmatzīmju rīkjosla|ilaro de legosignoj|järjehoidjad|\
    järjehoidjariba|kicholob'al taq kisamajib'al taq yaketal|kirjanmerkit|kirjanmerkkipalkki|\
    könyvjelző eszköztár|könyvjelzők|lajsta zapołožkow|laster-markak|laster-marken tresna-barra|\
    leabharmharcanna|legosignoj|lesezeichen|lesezeichen-symbolleiste|lišta záložek|marcadores|marcaje|\
    marcapachinas|marcapaginas|markah|marque-pages|mga bookmark|nodau tudalen|nzingalibbra|oznake|\
    panel faqerojtësish|panel záložiek|pasek zakładek|penanda buku|posek z zokłodkami|preferiti|\
    riñan man sa gara sun'|rědka cytańskich znamjenjow|sa raj sun nichrò' doj|sbare dai segnelibris|\
    sbarra dî nzingalibbra|segnalibri|segnapaginas|segnelibris|sinedoù|sinnalibros|tandabuku|techaukaha|\
    techaukaha rembiporu renda|thanh dấu trang|ticraḍ n yisebtar|traka sa zabilješkama|\
    trav d'utensils dals segnapaginas|vrstica zaznamkov|xatchoʻplar|xatchoʻplar paneli|yaketal|\
    yer imleri|yer imleri araç çubuğu|yer işaretleri|zabilješke|zakładki|zapołožki|zaznamki|zokłodki|\
    záložky|žymės|əlfəcinlər|əlfəcinlər paneli|γραμμή σελιδοδεικτών|σελιδοδείκτες|алатник со обележувачи|\
    бетбелгілер|бетбелгілер панелі|закладки|закладкі|лента с отметки|навори хатбаракҳо|обележивачи|\
    обележувачи|отметки|паліца закладак|панель закладок|трака са обележивачима|хатбаракҳо|էջանիշեր|\
    էջանիշերի վահանակ|էջանիշներ|էջանիշների գործեգաւտում|סימניות|סרגל כלים סימניות|الإشارات المرجعية|\
    العلامات|بُک مارکس|بک مارک ٹول بار|بک مارک ٹولبار|بک مارکس|توڵامرازی دڵخوازەکان|دڵخوازەکان|\
    شريط العلامات|نشانکها|نشووکا|نوار ابزار نشانکها|نوار ٱوزار نشووکا|बुकमार्क|बुकमार्क उपकरणपट्टी|\
    बुकमार्क औज़ारपट्टी|बुकमार्क टुलबार|बुकमार्कहरू|वाचनखूणा|वाचनखूणा साधनपट्टी|বুকমার্ক|বুকমার্কসমূহ|\
    বুকমার্কের সরঞ্জামদণ্ড|বুকমাৰ্কসমূহ|বুকমাৰ্কৰ টুলবাৰ|ਬੁੱਕਮਾਰਕ|ਬੁੱਕਮਾਰਕ ਟੂਲਬਾਰ|બુકમાર્ક|\
    புக்மார்க்குகள்|ఇష్టాంశాల పట్టీ|ఇష్టాంశాలు|బుక్మార్క్లు|ಬುಕ್ಮಾರ್ಕ್ಗಳು|അടയാളക്കുറിപ്പട്ട|\
    അടയാളക്കുറിപ്പുകൾ|ബുക്ക്മാര്ക്കുകള്|පොත්යොමු|පොත්යොමු මෙවලම් තීරුව|ที่คั่นหน้า|บุ๊กมาร์ก|\
    แถบเครื่องมือที่คั่นหน้า|სანიშნები|სანიშნების ხელსაწყოთა ზოლი|ዕልባቶች|ចំណាំ|របារឧបករណ៍ចំណាំ|ᱵᱩᱠᱢᱟᱨᱠ ᱠᱚ|\
    ᱵᱩᱠᱢᱟᱨᱠ ᱦᱚᱛᱷᱤᱭᱟᱨ|ブックマーク|ブックマークツールバー|书签|书签工具栏|書籤|書籤工具列|북마크|북마크 도구 모음
    """, plain)
}
