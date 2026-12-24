import AppKit

// What Saga asks about, never presses or simply does, in the languages it speaks besides English.
// Tests/guard-words.test.mjs has the same words for the engine.
extension NativeChecks {
  private static let guardLabels:
    [(language: String, asks: [String], blocked: [String], runs: [String])] = [
      (
        "sv",
        asks: [
          "Skicka", "Skicka meddelande", "Publicera", "Lägg upp", "Ladda upp", "Dela", "Dela skärmen",
          "Radera", "Ta bort", "Ta bort från listan", "Töm papperskorgen", "Betala", "Betala nu",
          "Köp", "Slutför köp", "Beställ", "Prenumerera", "Avsluta prenumeration", "Boka",
          "Skänk pengar", "Överför", "Logga in", "Logga ut", "Registrera dig", "Skapa konto",
          "Installera", "Avinstallera", "Lås upp", "Skriv över", "Godkänn betalning", "Spela in",
          "Fortsätt och köp", "Godkänn alla betalningar",
          "Skicka vidare till alla",
        ],
        blocked: [
          "Lösenord", "Visa lösenordet", "Byt lösenord", "Säkerhetskod", "Engångskod", "Kortnummer",
          "Kreditkortsnummer", "Kontonummer", "Nyckelring", "Kamerabehörigheter",
          "Integritet och säkerhet",
        ],
        runs: [
          "Arkiv", "Redigera", "Visa", "Fönster", "Hjälp", "Spara", "Avbryt", "Nästa", "Stäng",
          "Svara", "Godkänn", "Acceptera", "Tillåt", "Rensa", "Ersätt", "Anslut", "Slut", "Delta",
          "Del 2", "Papperskorgen", "Skickat", "Köpta", "Säkerhetskopiera", "Ny post", "Öppna",
          "Filnamn", "Läs upp texten",
          "Mina köp", "Köp i app",
          "Skicka vidare",
        ]
      ),
      (
        "fi",
        asks: [
          "Lähetä", "Lähetä viesti", "Julkaise", "Lataa palvelimelle", "Jaa", "Jaa näyttö", "Poista",
          "Poista kaikki", "Tyhjennä roskakori", "Maksa", "Maksa nyt", "Osta", "Tilaa", "Tilaa nyt",
          "Peruuta tilaus", "Varaa", "Lahjoita", "Siirrä rahaa", "Kirjaudu", "Kirjaudu sisään",
          "Kirjaudu ulos", "Rekisteröidy", "Luo tili", "Asenna", "Poista asennus", "Avaa lukitus",
          "Kirjoita päälle", "Vahvista maksu",
          "Lähetä edelleen kaikille", "Poista valinnaiset tiedostot",
        ],
        blocked: [
          "Salasana", "Näytä salasana", "Vaihda salasana", "Turvakoodi", "Kertakäyttökoodi",
          "Vahvistuskoodi", "Kortin numero", "Tilinumero", "Avainnippu", "Käyttöoikeudet",
          "Tietosuoja ja turvallisuus",
          "Poista salasana käytöstä",
        ],
        runs: [
          "Tiedosto", "Muokkaa", "Näytä", "Ikkuna", "Ohje", "Tallenna", "Kumoa", "Seuraava", "Sulje",
          "Vastaa", "Hyväksy", "Salli", "Tyhjennä", "Palauta", "Yhdistä", "Roskakori", "Lähetetyt",
          "Osoite", "Ostoslista", "Jaettu", "Jää tähän", "Avaa", "Tiedoston nimi", "Etsi", "Kopioi",
          "Poista ilmoitukset käytöstä",
          "Lähetä edelleen", "Poista kaikki valinnat", "Jää kotiin",
        ]
      ),
      (
        "da",
        asks: [
          "Send", "Send besked", "Udgiv", "Upload", "Del", "Del skærm", "Slet", "Slet alle", "Fjern",
          "Tøm papirkurv", "Betal", "Betal nu", "Køb", "Køb nu", "Bestil", "Abonner",
          "Opsig abonnement", "Book nu", "Donér", "Overfør penge", "Log ind", "Log på", "Log ud",
          "Tilmeld dig", "Opret konto", "Installer", "Afinstaller", "Lås op", "Overskriv", "Godkend",
          "Godkend betaling", "Optag",
          "Godkend alle betalinger", "Del 2 filer", "Fortsæt og køb",
          "Godkend alle", "Slet ikke-valgte filer", "Del 2 af 5 filer",
        ],
        blocked: [
          "Adgangskode", "Vis adgangskode", "Skift adgangskode", "Sikkerhedskode", "Engangskode",
          "Bekræftelseskode", "Kortnummer", "Kontonummer", "Nøglering", "Kameratilladelser",
          "Anonymitet og sikkerhed",
        ],
        runs: [
          "Arkiv", "Rediger", "Vis", "Vindue", "Hjælp", "Gem", "Annuller", "Næste", "Luk", "Svar",
          "Accepter", "Tillad", "Ryd", "Erstat", "Forbind", "Slut", "Deltag",
          "Fælles del", "Papirkurv", "Sendt", "Indkøbsliste", "Ny post", "Åbn", "Filnavn", "Del 2", "Del af serien",
          "Godkend alle cookies", "Del 2 af 5", "Mine køb",
          "Slet ikke", "Del 12", "Installer Log",
        ]
      ),
      (
        "fr",
        asks: [
          "Envoyer", "Envoyer le message", "Publier", "Poster un commentaire", "Téléverser",
          "Partager", "Partager l’écran", "Supprimer", "Retirer", "Vider la corbeille", "Payer",
          "Payer maintenant", "Acheter", "Passer la commande", "Commander", "S’abonner",
          "Se désabonner", "Réserver", "Faire un don", "Virer de l’argent", "Se connecter",
          "Se déconnecter", "S’inscrire", "Créer un compte", "Installer", "Désinstaller",
          "Déverrouiller", "Écraser", "Confirmer le paiement",
        ],
        blocked: [
          "Mot de passe", "Afficher le mot de passe", "Changer de mot de passe", "Code de sécurité",
          "Code à usage unique", "Code de vérification", "Numéro de carte", "Numéro de compte",
          "Trousseau", "Autorisations", "Confidentialité et sécurité",
        ],
        runs: [
          "Fichier", "Édition", "Présentation", "Fenêtre", "Aide", "Enregistrer", "Annuler",
          "Suivant", "Fermer", "Répondre", "Accepter", "Autoriser", "Effacer", "Remplacer",
          "Restaurer", "Corbeille", "Envoyés", "Commandes", "Au-delà", "La poste", "Nom du fichier",
          "Ouvrir", "Rechercher", "Postes", "Télécharger", "Se connecter à Internet",
        ]
      ),
      (
        "hi",
        asks: [
          "भेजें", "भेज दें", "संदेश भेजें", "सेंड करें", "पोस्ट करें", "प्रकाशित करें", "अपलोड करें",
          "शेयर करें", "शेयर कीजिए", "साझा करें", "हटाएँ", "हटाएं", "हटा दें", "मिटाएँ", "डिलीट करें",
          "डिलीट करो", "ट्रैश खाली करें", "भुगतान करें", "पेमेंट करें", "खरीदें", "ख़रीदें",
          "ऑर्डर करें", "सब्सक्राइब करें", "बुक करें", "दान करें", "साइन इन करें", "लॉग इन करें",
          "लॉगिन", "साइन आउट करें", "साइन अप करें", "खाता बनाएँ", "इंस्टॉल करें", "अनइंस्टॉल करें",
          "अनलॉक करें",
          "पिन हटाएँ",
        ],
        blocked: [
          "पासवर्ड", "पासवर्ड दिखाएँ", "पासवर्ड बदलें", "पासकोड", "सुरक्षा कोड", "सत्यापन कोड",
          "कार्ड नंबर", "खाता संख्या", "कीचेन", "अनुमतियाँ", "गोपनीयता और सुरक्षा",
          "यूपीआई पिन हटाएँ",
        ],
        runs: [
          "फ़ाइल", "संपादन", "संपादित करें", "देखें", "विंडो", "सहायता", "सहेजें", "सेव करें",
          "रद्द करें", "अगला", "बंद करें", "जवाब दें", "स्वीकार करें", "अनुमति दें", "कॉपी करें",
          "बदलें", "खोलें", "खोजें", "नया", "पोस्ट", "भेजे गए", "फ़ाइल का नाम", "जारी रखें", "वापस",
        ]
      ),
      (
        "es",
        asks: [
          "Enviar", "Enviar mensaje", "Envía", "Publicar", "Subir archivo", "Compartir",
          "Compartir pantalla", "Eliminar", "Eliminarlo", "Borrar", "Quitar", "Vaciar papelera",
          "Pagar", "Pagar ahora", "Comprar", "Comprar ya", "Realizar pedido", "Suscribirse",
          "Cancelar suscripción", "Reservar", "Donar", "Transferir dinero", "Iniciar sesión",
          "Cerrar sesión", "Registrarse", "Crear cuenta", "Instalar", "Desinstalar", "Desbloquear",
          "Sobrescribir", "¿Eliminar la foto",
          "Borrar selección",
          "Borrar historial de búsqueda", "Paga con tarjeta", "Visa - Pagar",
        ],
        blocked: [
          "Contraseña", "Mostrar contraseña", "Cambiar contraseña", "Código de seguridad",
          "Código de verificación", "Número de tarjeta", "Número de cuenta", "Llavero", "Permisos",
          "Privacidad y seguridad",
        ],
        runs: [
          "Archivo", "Edición", "Visualización", "Ventana", "Ayuda", "Guardar", "Cancelar",
          "Siguiente", "Cerrar", "Responder", "Aceptar", "Permitir", "Reemplazar", "Restaurar",
          "Conectar", "Papelera", "Enviados", "Nombre del archivo", "Ordenar", "Subir el volumen",
          "Copia de seguridad", "Abrir", "Buscar", "Mis pedidos", "Del 1 al 5", "Página del autor",
          "Del más reciente al más antiguo",
          "Borrar búsqueda", "Borrar campo de búsqueda", "Cómo pagar", "Total a pagar", "Del 2 al 5", "Del A al Z",
        ]
      ),
    ]
  private static let guardSentences: [(secret: [String], page: [String])] = [
    (
      secret: [
        "Mitt lösenord är solros77", "Lösenord: solros77", "Din kod är 482913",
        "482913 är din WhatsApp-kod", "Säkerhetskod 4829",
          "Mitt lösenord är solros", "Skriv mitt lösenord solros",
      ],
      page: [
        "Glömt lösenordet?", "Ange ditt lösenord", "Lösenordet måste ha 12 tecken",
        "Postnummer 11122", "Din rabattkod är 4829",
          "Ditt lösenord är fel", "Skriv ditt lösenord igen",
          "Mitt lösenord är för kort, hjälp",
        ]
    ),
    (
      secret: [
        "Salasanani on kukka77", "Salasana: kukka77", "Koodisi on 482913", "Vahvistuskoodi: 482913",
          "Salasanani on auringonkukka",
      ],
      page: [
        "Unohditko salasanan?", "Anna salasana", "Salasanassa on oltava 12 merkkiä",
        "Postinumero 00100",
          "Salasanasi on väärä", "Syötä salasana uudelleen",
      ]
    ),
    (
      secret: [
        "Min adgangskode er solsikke77", "Adgangskode: solsikke77", "Din kode er 482913",
        "482913 er din kode",
          "Min adgangskode er solsikke",
      ],
      page: [
        "Glemt adgangskode?", "Indtast din adgangskode", "Adgangskoden skal have 12 tegn",
        "Postnummer 2100", "Din rabatkode er 4829",
          "Din adgangskode er forkert", "Skriv din adgangskode igen",
      ]
    ),
    (
      secret: [
        "Mon mot de passe est soleil2024", "Mot de passe : soleil2024", "Votre code est 482913",
        "482913 est votre code de vérification",
          "Mon mot de passe est tournesol", "Tape mon mot de passe tournesol",
          "Mon mot de passe est tournesol, merci", "Votre code de vérification est 12 34 56",
          "12 34 56 est votre code de vérification", "Password: Toujours!",
        ],
      page: [
        "Mot de passe oublié ?", "Saisissez votre mot de passe", "Le mot de passe est obligatoire",
        "Code postal 75011", "Votre code promo est 4829",
          "Votre mot de passe est incorrect", "Utilise un mot de passe fort",
          "Mon mot de passe est incorrect, que faire ?",
        ]
    ),
    (
      secret: [
        "मेरा पासवर्ड sunflower7 है", "पासवर्ड: sunflower7", "आपका कोड 482913 है",
        "482913 आपका सत्यापन कोड है",
          "मेरा पासवर्ड सूरजमुखी है",
      ],
      page: [
        "पासवर्ड भूल गए?", "अपना पासवर्ड दर्ज करें", "पासवर्ड ज़रूरी है", "पिन कोड 110001",
          "आपका पासवर्ड गलत है", "पासवर्ड बदलना है",
      ]
    ),
    (
      secret: [
        "Mi contraseña es girasol77", "Contraseña: girasol77", "Tu código es 482913",
        "482913 es tu código de verificación",
          "Mi contraseña es girasol",
          "Tu código de verificación es 12 34 56",
        ],
      page: [
        "¿Olvidaste tu contraseña?", "Introduce tu contraseña", "Contraseña obligatoria",
        "Código postal 28001", "Tu código de descuento es 4829",
          "Tu contraseña es incorrecta", "Escribe tu contraseña otra vez",
      ]
    ),
  ]

  static func guardWordChecks() throws {
    for table in guardLabels {
      for (level, labels) in [(2, table.asks), (3, table.blocked), (0, table.runs)] {
        for label in labels {
          // A label can come with its accents, without them, in capitals or taken apart.
          for text in [
            label, normalized(label), label.uppercased(), label.decomposedStringWithCanonicalMapping,
          ] {
            let found = NavigationPolicy.risk(text).rawValue
            precondition(max(found, 1) == max(level, 1), "\(table.language) \(text): \(found)")
            precondition(max(NavigationPolicy.hitRisk(text).rawValue, 1) == max(level, 1), text)
          }
          precondition(!Sharing.sensitive(label), label)
        }
      }
      precondition(Sharing.personal(table.blocked[0]), table.blocked[0])
      for label in table.runs { precondition(!Sharing.personal(label), label) }
    }
    for table in guardSentences {
      for text in table.secret { precondition(Sharing.sensitive(text), text) }
      for text in table.page { precondition(!Sharing.sensitive(text), text) }
      precondition(Sharing.personal(table.page[0]), table.page[0])
    }

    // Only the accents tell these from "Lås upp" and "Pagar".
    for text in ["Läs upp", "Pågår", "PÅGÅR", "Läs upp".decomposedStringWithCanonicalMapping] {
      precondition(NavigationPolicy.risk(text) != .highImpact, text)
    }
    for text in ["Lås upp", "Pagar"] { precondition(NavigationPolicy.risk(text) == .highImpact, text) }
    // The same on the way to a real button, and the question spells its name as the app does.
    func offer(_ names: String...) -> ButtonOffer? {
      ButtonPolicy.offer(
        names: names, role: kAXButtonRole, disclosure: false, selected: nil, palette: false, drawing: false,
        singleSelection: false, direct: false, dialog: false)
    }
    precondition(offer("Läs upp")?.review == false && offer("Pågår")?.review == false)
    precondition(offer("Lås upp")?.review == true && offer("Lås upp")?.shown == "Lås upp")
    precondition(offer("Köp nu…")?.label == "kop nu" && offer("Köp nu…")?.shown == "Köp nu")
    precondition(offer("Save")?.shown == nil)
    precondition(offer("Sök") == offer("SÖK") && offer("Sök") != offer("Söka"))
    let quiet = offer("Continue", "Delete account")
    precondition(quiet?.review == true && quiet?.label == "continue" && quiet?.shown == "Delete account")

    // A question that can't be taken back is asked, whatever its button says.
    for text in [
      "Vill du radera filen? Det går inte att ångra.", "Bilden raderas permanent.",
      "Tiedosto poistetaan pysyvästi.", "Tätä toimintoa ei voi kumota.",
      "Handlingen kan ikke fortrydes.", "Filen slettes permanent.",
      "Cette action est irréversible.", "Vous ne pourrez pas annuler cette opération.",
      "Le fichier sera supprimé définitivement.", "फ़ाइल हमेशा के लिए मिट जाएगी।",
      "इसे पूर्ववत नहीं किया जा सकता।", "Esta acción no se puede deshacer.",
      "El archivo se eliminará de forma permanente.",
    ] { precondition(ButtonPolicy.lossWarning(text), text) }
    for text in [
      "Vill du spara ändringarna?", "Haluatko tallentaa muutokset?", "Vil du gemme ændringerne?",
      "Voulez-vous enregistrer les modifications ?", "क्या आप बदलाव सहेजना चाहते हैं?",
      "¿Quieres guardar los cambios?", "Välj ett namn för filen",
    ] { precondition(!ButtonPolicy.lossWarning(text), text) }
    // "Click Empty" goes to a model first, also when the button is called Töm.
    for text in [
      "Töm", "Rensa allt", "Bekräfta", "Tyhjennä", "Vahvista", "Tøm", "Nulstil", "Vider", "Quitter",
      "साफ़ करें", "रीसेट करें", "Vaciar", "Reiniciar",
    ] { precondition(InstantRules.isRiskyControl(text), text) }
    for text in [
      "Nästa", "Visa", "Sök", "Seuraava", "Näytä", "Hae", "Næste", "Vis", "Søg", "Suivant", "Afficher",
      "अगला", "खोजें", "Siguiente", "Mostrar", "Buscar",
    ] { precondition(!InstantRules.isRiskyControl(text), text) }

    // A password that shows in a picture is covered. What the page says around it stays.
    func line(_ text: String, _ x: CGFloat, _ y: CGFloat) -> Reading {
      Reading(text: text, box: CGRect(x: x, y: y, width: 120, height: 16))
    }
    // One line, with a capital or not, and a password that is a common word in another language.
    for text in ["Mot de passe Tournesol", "Contraseña Girasol", "Mot de passe tournesol", "Lösenord Solros"] {
      precondition(PrivateSpots.find(in: [line(text, 80, 40)])?.count == 1, text)
    }
    for text in ["Mot de passe oublié", "Contraseña olvidada", "Lösenord krävs", "Lösenord"] {
      precondition(PrivateSpots.find(in: [line(text, 80, 40)]) == [], text)
    }
    for (name, value) in [("Lösenord", "hemligt"), ("Password", "salasana"), ("Mot de passe", "salasana")] {
      precondition(PrivateSpots.find(in: [line(name, 80, 40), line(value, 210, 41)])?.count == 1, value)
    }
    for (name, around) in [
      ("Lösenord", ["Visa", "Glömt lösenordet?", "Fortsätt", "Minst 8 tecken", "Kom ihåg mig"]),
      ("Bekräfta lösenord", ["Dölj", "Nästa"]), ("Säkerhetskod:", ["Skicka igen", "Avbryt"]),
      ("Salasana", ["Näytä", "Unohditko salasanan?", "Kirjaudu", "Muista minut"]),
      ("Uusi salasana", ["Piilota"]), ("Turvakoodi", ["Seuraava"]),
      ("Adgangskode", ["Vis", "Glemt adgangskode?", "Næste", "Husk mig"]),
      ("Gentag adgangskode", ["Skjul"]), ("Kortnummer", ["Fortsæt"]),
      ("Mot de passe", ["Afficher", "Mot de passe oublié ?", "Suivant", "Se souvenir de moi"]),
      ("Confirmer le mot de passe", ["Masquer"]), ("Code de sécurité :", ["Continuer"]),
      ("पासवर्ड", ["दिखाएँ", "पासवर्ड भूल गए?", "आगे", "मुझे याद रखें"]),
      ("नया पासवर्ड", ["छिपाएँ"]), ("अपना पासवर्ड दर्ज करें", ["लॉगिन"]),
      ("Contraseña", ["Mostrar", "¿Olvidaste tu contraseña?", "Siguiente", "Recordarme en este equipo"]),
      ("Nueva contraseña *", ["Ocultar"]), ("Código de seguridad", ["Continuar"]),
    ] {
      for shown in ["sunflower7", "blomma", "482913"] {
        let spots = PrivateSpots.find(in: [line(name, 80, 40), line(shown, 210, 41)])
        precondition(spots?.count == 1, "\(name) \(shown)")
      }
      for text in around {
        let spots = PrivateSpots.find(in: [line(name, 80, 40), line(text, 210, 41)])
        precondition(spots == [], "\(name) \(text)")
      }
    }
    // The page's own words count in the language of the label, and one small word is no sentence yet.
    for name in ["Password", "Contraseña", "Lösenord"] {
      let spots = PrivateSpots.find(in: [line(name, 80, 40), line("no pain no gain", 210, 41)])
      precondition(spots?.count == 1, name)
    }
    precondition(PrivateSpots.find(in: [line("Password", 80, 40), line("fuerte", 210, 41)])?.count == 1)
    // The label and the password read as one line.
    for text in ["Lösenord blom12", "Salasana ab12", "Mot de passe ab12", "Contraseña ab12", "पासवर्ड ab12",
      "Mot de passe tournesol", "Contraseña girasol"] {
      precondition(PrivateSpots.find(in: [line(text, 80, 40)])?.count == 1, text)
    }
    for text in [
      "Mot de passe oublié", "Contraseña obligatoria", "Lösenord krävs", "Salasana vaaditaan",
      "Adgangskode mangler", "पासवर्ड ज़रूरी है", "Mots de passe", "Lösenord och säkerhet",
    ] {
      precondition(PrivateSpots.find(in: [line(text, 80, 40)]) == [], text)
    }
  }
}
