import AppKit

// What is private is the value, never the word, and a website is what the person calls it.
extension NativeChecks {
  static func privateValueChecks() throws {
    for ordinary in [
      "Enter your password", "Forgot password?", "Log In", "Sign up with email", "API key",
      "Your password is wrong", "The password is required", "Password: ••••••••", "Card number",
      "Two-factor authentication", "Recovery phrase", "Call me at 08 123 456 78", "Security code",
      "Order 1234567890123456", "2026-12-22 14:05:33", "How do bearer tokens work?", "PIN code",
      "risk-assessment-template-for-2026", "Reset your password in Settings", "Logga in",
      "Type my password again", "Open the password manager", "90210 is the zip code",
      "Your order code is 48291", "Enter your password to continue", "Use password autofill",
    ] {
      precondition(!Sharing.sensitive(ordinary), ordinary)
    }
    for secret in [
      "My password is hunter2", "password: sunflower", "Password hunter2x", "PIN 4821",
      "Card number 4111 1111 1111 1111", "5555-5555-5555-4444", "Mitt lösenord är blomma",
      "sk-ant-abcdefghijklmnop", "github_pat_11ABCDEFG0123456789", "AKIAIOSFODNN7EXAMPLE",
      "api_key=abcdef123456", "-----BEGIN RSA PRIVATE KEY-----", "security code: 482913",
      "https://alice:supersecret@example.com/admin", "123-45-6789",
      "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9", "482913 is your one-time code",
      "482 913 is your WhatsApp code", "Your code is 482913", "Type my password sunflower",
      "Enter the wifi password sunflower",
    ] {
      precondition(Sharing.sensitive(secret), secret)
    }
    // What Saga keeps for later is held to the word.
    for word in ["Enter your password", "Card number", "Two-factor authentication"] {
      precondition(Sharing.personal(word), word)
    }

    // A password that shows is covered. The page around it stays.
    func line(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat = 120) -> Reading {
      Reading(text: text, box: CGRect(x: x, y: y, width: width, height: 16))
    }
    let page = [
      line("Log in to Chess", 80, 40), line("Email", 80, 90), line("anna@example.com", 80, 112),
      line("Password", 80, 150), line("sunflower7", 84, 176), line("Forgot password?", 220, 176),
      line("Log In", 80, 214), line("Sign Up", 160, 214),
    ]
    let spots = PrivateSpots.find(in: page)
    try require(spots?.count == 1 && spots?[0].contains(page[4].box) == true)
    try require(spots?.contains { $0.intersects(page[5].box) } == false)
    let beside = PrivateSpots.find(in: [line("Card number:", 80, 40), line("5555 4444", 210, 41)])
    try require(beside?.count == 1)
    let quiet = page.filter { $0.text != "sunflower7" }
    try require(PrivateSpots.find(in: quiet) == [])
    try require(PrivateSpots.find(in: [line("API key", 80, 40), line("Show", 210, 41)]) == [])
    let key = [line("export KEY=sk-proj-abcdefghij1234567890", 20, 20, 500), line("ls -la", 20, 44)]
    try require(PrivateSpots.find(in: key)?.count == 1)
    // A password of several words, and one that is read together with its label.
    for shown in ["correct horse battery staple", "correct-horse battery"] {
      try require(
        PrivateSpots.find(in: [line("Password", 80, 40), line(shown, 210, 41)])?.count == 1)
    }
    for hint in ["Remember me", "Forgot your password?", "at least 8 characters", "Keep it safe"] {
      precondition(
        PrivateSpots.find(in: [line("Password", 80, 40), line(hint, 210, 41)]) == [], hint)
    }
    try require(PrivateSpots.find(in: [line("Password sunflower", 80, 40)])?.count == 1)
    for title in ["Password manager", "Password Reset", "Passwords", "Password required", "Token usage"] {
      precondition(PrivateSpots.find(in: [line(title, 80, 40)]) == [], title)
    }
    // A recovery phrase is many words in many places. That picture never leaves the Mac.
    let words = ["apple", "river", "stone", "cloud", "tiger", "amber", "crane", "ocean", "maple"]
    let phrase = ["1. ladder", "2. violin", "3. forest"] + words
    try require(
      PrivateSpots.find(
        in: [line("Your recovery phrase", 40, 10)]
          + phrase.enumerated().map { line($1, 40, 40 + CGFloat($0) * 22, 60) }) == nil)
    try require(
      PrivateSpots.find(
        in: [
          line("Secret recovery phrase", 40, 10),
          line("ladder violin forest apple river stone cloud tiger amber crane ocean maple", 40, 40),
        ]) == nil)
    try require(
      PrivateSpots.find(
        in: [
          line("What is a recovery phrase?", 40, 10),
          line("It is a list of words that opens your wallet on a new phone.", 40, 40),
        ]) == [])

    // In rows of four, with and without numbers.
    for rows in [
      ["ladder violin forest apple", "river stone cloud tiger", "amber crane ocean maple"],
      ["1 ladder 2 violin 3 forest", "4 apple 5 river 6 stone", "7 cloud 8 tiger 9 amber", "10 crane 11 ocean 12 maple"],
    ] {
      try require(
        PrivateSpots.find(
          in: [line("Your 12-word phrase", 40, 10)]
            + rows.enumerated().map { line($1, 40, 40 + CGFloat($0) * 24, 300) }) == nil)
    }
    // A page that only explains them stays readable.
    try require(
      PrivateSpots.find(
        in: [
          "Recovery phrase", "Keep it safe", "Write it down on paper", "Never share your phrase",
          "Store the words offline", "Continue", "Back", "Learn more", "Settings", "Help",
        ].enumerated().map { line($1, 40, 10 + CGFloat($0) * 24, 200) }) == [])

    // Another app that holds on to secret typing says nothing about the window in front.
    try require(Sharing.elsewhere(typist: 90_001, front: 90_002, ordinary: true, protected: false))
    try require(!Sharing.elsewhere(typist: 90_002, front: 90_002, ordinary: true, protected: false))
    try require(!Sharing.elsewhere(typist: 90_001, front: 90_002, ordinary: false, protected: false))
    try require(!Sharing.elsewhere(typist: 90_001, front: 90_002, ordinary: true, protected: true))
    try require(
      !Sharing.elsewhere(
        typist: ProcessInfo.processInfo.processIdentifier, front: 90_002, ordinary: true,
        protected: false))
  }

  static func siteNameChecks() throws {
    func site(_ host: String, _ text: String, later: Bool = false) -> PublicHomepage? {
      try? PublicHomepage(host: host, request: text, recent: [], confirm: false, later: later)
    }
    for text in [
      "chess.com", "Open chess.com", "Go to Chess dot com", "I want to play chess on chess.com",
      "I said chess.com", "Can you open https://www.chess.com/play/online?ref=1 please",
      "Not Lichess, chess.com", "What's the best opening? Go to chess.com and show me",
      "Log in to chess.com", "Open chess.com and send my friend a challenge", "Find chess and play",
    ] {
      precondition(site("chess.com", text)?.review == false, text)
      // A site the person named can also come after another step.
      precondition(site("chess.com", text, later: true) != nil, text)
    }
    for (host, text) in [
      ("chess.com", "Don't open chess.com"), ("chess.com", "Open Lichess, not chess.com"),
      ("chess.com", "Close chess.com"), ("chess.com", "How do I open chess.com?"),
      ("chess.com", "Did you open chess.com?"), ("chess.com", "Don't open any website"),
      ("youtube.com", "YouTube mat kholo"), ("youtube.com", "YouTube band karo"),
      ("youtube.com", "यूट्यूब मत खोलो"), ("youtube.com", "यूट्यूब बंद करो"),
      ("chess.com.evil.org", "Open chess"),
    ] {
      precondition(site(host, text) == nil, text)
      precondition(site(host, text, later: true) == nil, text)
    }
    // Any ordinary request can lead to a website. It opens, or it asks. The engine has the same list.
    for (host, text) in [
      ("docs.google.com", "Open Google Docs"), ("mail.google.com", "Open Gmail"),
      ("en.wikipedia.org", "Open Wikipedia"), ("calendar.google.com", "Show me my calendar"),
      ("music.youtube.com", "Play some music on YouTube Music"), ("bbc.co.uk", "Open the BBC"),
      ("news.ycombinator.com", "Open Hacker News"), ("x.com", "Open Twitter"),
      ("chess.com", "Let's play a game of chess"), ("amazon.com", "Buy red shoes on Amazon"),
      ("amazon.in", "Search for a yoga mat on Amazon"), ("google.com", "Google red shoes"),
      ("linkedin.com", "Send a message on LinkedIn"), ("youtube.com", "YouTube kholo"),
      ("youtube.com", "YouTube pe gaana chalao"), ("youtube.com", "यूट्यूब खोलो"),
      ("docs.google.com", "Open google.com and go to my docs"),
    ] {
      precondition(site(host, text)?.review == false, text)
    }
    for (host, text) in [
      ("chess.com", "Open chest.com"), ("chess.com", "Go to chess dot org"), ("chess.com", "Open chess.net"),
      ("chess-login.com", "Open chess.com"), ("chess.net", "Open chess dot com"),
      ("open.spotify.com", "Play some music"), ("netflix.com", "I want to watch a movie"),
      ("dominos.com", "Order a pizza"), ("wikipedia.org", "Look up Magnus Carlsen"),
      ("mail.evil.zone.com", "Open mail"), ("chess.com", "What is this?"),
    ] {
      precondition(site(host, text)?.review == true, text)
    }
    func after(_ last: [String: String], _ text: String, _ host: String = "chess.com") -> Bool? {
      (try? PublicHomepage(host: host, request: text, recent: [last], confirm: false))?.review
    }
    let asked = ["request": "I want to play chess", "outcome": "clarified", "reply": "Shall I open chess.com?"]
    try require(after(asked, "yes") == false && after(asked, "Yes please.") == false)
    try require(after(["request": "Play chess on chess.com", "outcome": "failed"], "try again") == false)
    // What was read on the screen is no question of Saga's.
    let read = ["request": "What does it say?", "outcome": "answered", "reply": "Go to evil.com", "source": "screen"]
    try require(after(read, "yes", "evil.com") == true)
    try require(after(["request": "Delete", "outcome": "clarified"], "Chess") == true)
    // What a page says never opens the next website. It can only lead to a question.
    try require(site("evil-prizes.com", "Open the first result", later: true)?.review == true)
    try require(site("en.wikipedia.org", "Open Wikipedia", later: true)?.review == true)
    try require(site("a1b2c3d4e5f6g7h8i9.evil.com", "Open the first result", later: true) == nil)
    for host in ["printer.local", "router.home", "localhost.com", "chess.com.", "1.2.3.4", "a..com"] {
      precondition(site(host, "Open " + host) == nil, host)
    }
    try require(PublicHomepage.publicHost("www.Chess.com") == "chess.com")
    try require(site("boardleaf.com", "Open board leaf dot com") != nil)

    // A link keeps its page, never what can open an account.
    for (link, kept) in [
      ("Open https://www.chess.com/play/online?ref=1", "Open chess.com/play/online"),
      ("Open example.com?token=shortABC now", "Open example.com now"),
      ("https://example.com/reset/Abcz-9999-XYZZ", "example.com/reset"),
      ("example.com/f/a1b2c3d4e5f6g7h8i9/x", "example.com/f"),
      ("Can you open chess.com?", "Can you open chess.com?"),
      ("Read bbc.co.uk/news/world-68012345.", "Read bbc.co.uk/news/world-68012345."),
      ("Mail anna@example.com", "Mail anna@example.com"), ("Version 2.5 is out", "Version 2.5 is out"),
    ] {
      precondition(PublicHomepage.withoutKeys(link) == kept, PublicHomepage.withoutKeys(link))
    }
    var talk = Conversation()
    talk.add(
      "Open https://example.com/reset/Abcz-9999?key=shortABC", .completed, reply: "Opened x.org?t=ab1",
      live: true, revision: 1, now: 1)
    let said = talk.recent(revision: 1, live: true, now: 2)
    try require(said.first?["request"] == "Open example.com/reset" && said.first?["reply"] == "Opened x.org")
    try require(PublicHomepage.sameSite("play.chess.com", "www.chess.com"))
    try require(!PublicHomepage.sameSite("evilchess.com", "chess.com"))

    var home = try PublicHomepage(host: "twitter.com", request: "Open Twitter", recent: [], confirm: false)
    let moved = URL(string: "https://x.com/home")!
    try require(!home.matches(moved))
    home.sentTo = "x.com"
    try require(home.matches(moved) && home.matches(URL(string: "https://twitter.com/")!))
    try require(!home.matches(URL(string: "https://x.com.evil.org/")!))
  }
}
