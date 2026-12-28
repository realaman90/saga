import Foundation

/// The words on buttons that send, delete, pay, share, sign in or show a password, in the languages
/// Saga speaks besides English. Engine/guard-words.ts has the same lists in the same order, and
/// Tests/guard-words.test.mjs fails when they differ.
///
///   "word"    anywhere in the label, as a whole word
///   "stem*"   the start of a word
///   "*part*"  anywhere inside a word
///   "^word"   only as the first word
///   "=word"   only as the whole label
///   "a .. b"  up to three words between them
///   "#"       any number
enum GuardWords {
  typealias Lists = [String: [String]]

  // Harmless, although a word in it is on a list. These are taken out of the label first.
  static let spared: Lists = [
    "sv": [
      "e post", "ny post", "inkommande post", "utgående post", "skickad post", "=skicka vidare", "=skicka vidare som bilaga",
      "sluta dela", "dela upp", "dela cell*", "dela kolumn*", "=köp i app", "=mina köp", "=dina köp",
      "=tidigare köp", "=senaste köp", "=visa köp", "visa alla köp", "visa mina köp", "visa dina köp",
      "lägg upp och ner",
    ],
    "fi": [
      "poista .. käytöstä", "poista .. valinta", "poista .. valinnat", "poista .. mykistys", "poista .. kiinnitys",
      "poista suodat*", "poista lihavointi", "poista kursivointi", "poista alleviivaus",
      "=lähetä edelleen", "=lähetä edelleen liitteenä", "jää tälle", "jää tähän", "jää kotiin", "jää pois", "jää odottamaan", "tilaa jäljellä", "tilaa vapaana",
      "tilaa käytettävissä", "tilaa on",
    ],
    "da": [
      "e post", "al post", "ny post", "hent post", "hent ny post", "exchange post",
      "indgående post", "udgående post", "uønsket post", "=køb i app", "=mine køb", "=dine køb",
      "=tidligere køb", "=seneste køb", "=vis køb", "vis alle køb", "vis mine køb", "vis dine køb",
      "=slet ikke", "=slet ingen",
      "=slet intet", "=godkend alle cookies", "=del ikke", "del af", "=del #", 
      "=del # af #", "=installer log", 
    ],
    "fr": [
      "se connecter au .. réseau", "se connecter à .. réseau", "se connecter au wi fi",
      "se connecter au .. serveur", "se connecter à .. serveur", "ne plus partager", "au delà",
      "par delà", "nouveau record", "record personnel", "record du monde",
      "se connecter à internet", "connectez vous à internet", "se connecter automatiquement",
      "casque de sécurité", "veste de sécurité", "ceinture de sécurité", "sécurité routière",
    ],
    "hi": [
      "म्यूट हटाएं", "प्रिंट निकालें", "सुरक्षा टोपी", "सुरक्षा हेलमेट",
      "सुरक्षा जैकेट", "सुरक्षा बेल्ट",
    ],
    "es": [
      "copia de seguridad", "copias de seguridad", "casco de seguridad", "chaleco de seguridad",
      "cinturón de seguridad", "caja de seguridad", "dejar de compartir", "quitar silencio",
      "quitar el silencio", "quitar negrita", "quitar cursiva", "quitar subrayado",
      "quitar .. filtro*", "borrar .. filtro*", "=borrar búsqueda", "=borrar la búsqueda", "=borrar texto de búsqueda",
      "=borrar campo de búsqueda", "=borrar el campo de búsqueda", "borrar formato",
      "borrar texto", "goma de borrar", "nuevo récord", "récord personal", "récord mundial", "del más",
      "del menos", "del mayor", "del menor", "del último", "del pedido", "del producto", "del cliente",
      "del usuario", "del viaje", "del sistema", "del equipo", "del grupo", "del proyecto",
      "del sitio", "del autor", "del archivo", "del texto", "del fondo", "del mes", "del día",
      "del dispositivo", "del servidor", "del portapapeles", "del # al", "=del a al z", "=del z al a", "cómo pagar", "por pagar", "sin pagar", "antes de pagar", "formas de pagar", "total a pagar", "importe a pagar",
    ],
  ]

  // These ask first.
  static let high: Lists = [
    "sv": [
      "skicka", "lämna in", "sänd nu", "sänd live", "posta", "publicera", "lägg upp", "ladda upp",
      "dela", "radera", "ta bort", "avlägsna", "släng", "lägg .. papperskorg*", "till papperskorg*",
      "töm papperskorg*", "betala", "swisha", "till kassan", "=kassa", "=kassan", "köp", "köpa",
      "slutför .. köpet", "beställ",
      "beställa", "förbeställ", "slutför .. beställning*", "slutför .. betalning*",
      "bekräfta .. beställning*", "bekräfta .. betalning*", "prenumerera", "avprenumerera",
      "abonnera", "säg upp", "avsluta .. prenumeration*", "avsluta .. abonnemang*",
      "avbryt .. prenumeration*", "avbryt .. abonnemang*", "boka", "avboka", "avbeställ", "donera",
      "skänk en", "skänk pengar", "överför", "överföra", "flytta pengar", "ta ut pengar", "=ta ut",
      "lägg .. bud", "logga in", "logga ut", "=registrera", "registrera dig", "registrera .. konto",
      "registrera .. enhet*", "anmäl dig", "anmäl mig", "skapa .. konto", "installera",
      "avinstallera", "auktorisera", "attestera", "signera", "godkänn .. betalning*",
      "godkänn .. överföring*", "bevilja", "ge .. åtkomst", "tillåt .. åtkomst", "begär .. åtkomst",
      "förfråga .. åtkomst", "=lås upp", "lås upp med", "lås upp .. konto*", "lås upp .. enhet*",
      "lås upp .. skärm*", "lås upp .. mac", "lås upp .. iphone", "nollställ", "återställ all*",
      "återställ .. inställning*", "återställ .. fabriks*", "återställ .. standard*", "skriv över",
      "återkalla", "spela in", "starta inspelning*",
    ],
    "fi": [
      "lähetä", "lähettää", "jätä hakemus", "postaa", "julkaise", "lataa palveluun",
      "lataa palvelimelle", "^jaa", "ja jaa", "jaa näyttö", "poista", "poistaa", "tuhoa", "pyyhi",
      "roskakoriin", "=roskiin", "tyhjennä .. roskakori", "tyhjennä .. levy", "tyhjennä .. laite",
      "tyhjennä .. mac", "tyhjennä .. iphone", "tyhjennä .. ipad", "maksa", "maksamaan", "kassalle",
      "=kassa", "osta", "^tilaa", "ja tilaa", "ennakkotilaa", "tee tilaus", "vahvista .. tilaus",
      "vahvista .. maksu", "hyväksy .. maksu", "peru .. tilaus", "peruuta .. tilaus",
      "lopeta .. tilaus", "irtisano", "^varaa", "ja varaa", "vahvista .. varaus", "peru .. varaus",
      "peruuta .. varaus", "lahjoita", "siirrä rahaa", "tee .. siirto", "nosta rahaa",
      "tee tarjous", "=huuda", "kirjaudu", "kirjaa sisään", "kirjaa ulos", "rekisteröidy",
      "rekisteröi", "luo .. tili", "luo .. käyttäjätili", "luo .. tunnus", "asenna", "valtuuta",
      "=salli käyttö", "salli .. pääsy", "anna .. pääsy", "pyydä .. pääsy*", "avaa .. lukitus",
      "nollaa", "palauta .. oletus*", "palauta .. tehdasas*", "ylikirjoita", "kirjoita päälle",
      "mitätöi", "nauhoita", "äänitä", "käynnistä .. äänitys", "käynnistä .. tallennus",
      "aloita .. tallennus", "aloita .. tallentaminen", "aloita .. äänitys", "aloita .. nauhoitus",
    ],
    "da": [
      "indsend", "afsend", "aflever", "udgiv", "offentliggør", "publicer", "=slå op", "=læg op",
      "^del", "og del", "del skærm*", "slet", "slette", "fjern", "fjerne", "til papirkurv*",
      "læg .. papirkurv*", "tøm papirkurv*", "betal", "betale", "til betaling", "til kassen",
      "køb", "købe", "bestil", "bestille",
      "forudbestil", "gennemfør .. bestilling", "gennemfør .. ordre", "afgiv .. ordre",
      "afgiv .. bestilling", "bekræft .. bestilling", "bekræft .. betaling", "abonner", "tilmeld",
      "afmeld", "frameld", "opsig", "book nu", "book tid", "book en", "reserver", "afbook",
      "afbestil", "=doner", "doner nu", "doner til", "overfør", "overføre", "hæv penge", "=hæv",
      "udbetal", "=byd", "byd nu", "afgiv .. bud", "log ind", "log på", "log ud", "log af",
      "logge ind", "logge ud", "=registrer", "registrer dig", "registrer .. konto",
      "registrer .. enhed", "opret .. konto", "opret .. bruger", "^installer", "og installer",
      "afinstaller", "godkend", "giv .. adgang", "tillad .. adgang", "anmod om .. adgang",
      "bed om .. adgang", "lås .. op", "nulstil", "nulstille", "overskriv", "tilbagekald", "optag",
      "start .. optagelse",
    ],
    "fr": [
      "envoyer", "envoyez", "renvoyer", "soumettre", "soumettez", "publier", "publiez", "poster un",
      "poster une", "poster sur", "téléverser", "mettre en ligne", "partager", "partagez",
      "supprimer", "supprimez", "supprime", "effacer .. contenu", "effacer .. données",
      "effacer .. disque", "effacer .. appareil", "effacer .. mac", "effacer .. iphone",
      "effacer .. ipad", "effacer définitivement", "effacer et", "retirer", "retirez", "enlever",
      "à la corbeille", "vers la corbeille", "placer .. corbeille", "mettre .. corbeille",
      "vider .. corbeille", "payer", "payez", "procéder au paiement", "passer au paiement",
      "confirmer .. paiement", "valider .. paiement", "autoriser .. paiement", "acheter", "achetez",
      "^commander", "et commander", "précommander", "passer .. commande", "valider .. commande",
      "confirmer .. commande", "finaliser .. commande", "finaliser .. achat", "finalisez .. achat",
      "valider .. panier", "s'abonner", "abonnez vous", "désabonner", "désabonnez", "désinscrire",
      "résilier", "réserver", "réservez", "confirmer .. réservation", "faire un don",
      "faites un don", "donner maintenant", "=je donne", "effectuer .. virement",
      "faire un virement", "valider .. virement", "transférer .. argent", "virer .. argent",
      "transférer .. fonds", "enchérir", "faire une offre", "se connecter", "me connecter",
      "connectez vous", "=connexion", "se déconnecter", "me déconnecter", "déconnectez vous",
      "=déconnexion", "ouvrir une session", "ouvrir la session", "fermer la session",
      "fermer ma session", "s'identifier", "identifiez vous", "s'inscrire", "inscrivez vous",
      "=inscription", "s'enregistrer", "créer .. compte", "^installer", "et installer",
      "tout installer", "^installez", "désinstaller", "approuver", "autoriser .. accès",
      "donner .. accès", "demander .. accès", "accorder .. accès", "déverrouiller", "déverrouillez",
      "réinitialiser", "remettre à zéro", "écraser", "révoquer", "lancer .. enregistrement",
      "démarrer .. enregistrement", "commencer .. enregistrement", "enregistrer .. écran",
    ],
    "hi": [
      "भेजें", "भेजो", "भेजिए", "भेजिये", "भेज दें", "भेज दो", "=सेंड", "सेंड करें", "=सबमिट",
      "सबमिट करें", "=दर्ज करें", "जमा करें", "पोस्ट करें", "प्रकाशित करें", "पब्लिश करें",
      "=अपलोड", "अपलोड करें", "=शेयर", "शेयर करें", "साझा करें", "हटाएं", "हटायें", "हटाओ", "हटाइए",
      "हटा दें", "हटा दो", "मिटाएं", "मिटायें", "मिटाओ", "मिटा दें", "मिटा दो", "=डिलीट",
      "डिलीट करें", "डिलीट और", "डिलिट करें", "रिमूव करें", "=निकालें", "से निकालें",
      "पैसे निकालें", "वाइप करें", "रद्दी में डालें", "रद्दी में मूव", "रद्दी में ले जाएं",
      "रद्दी खाली", "ट्रैश में डालें", "ट्रैश में ले जाएं", "ट्रैश खाली", "कूड़ेदान में डालें",
      "कूड़ेदान खाली", "भुगतान करें", "भुगतान पर जाएं", "भुगतान की पुष्टि", "पेमेंट करें",
      "पे करें", "पैसे दें", "चुकाएं", "=चेकआउट", "चेकआउट करें", "खरीदें", "खरीदो", "खरीदिए",
      "खरीद लें", "ऑर्डर करें", "ऑर्डर दें", "ऑर्डर की पुष्टि", "=सब्सक्राइब", "सब्सक्राइब करें",
      "सब्स्क्राइब करें", "सबस्क्राइब करें", "=अनसब्सक्राइब", "अनसब्सक्राइब करें", "सदस्यता लें",
      "सदस्यता छोड़ें", "सदस्यता रद्द", "सदस्यता खत्म", "बुक करें", "बुकिंग करें", "आरक्षित करें",
      "दान करें", "दान दें", "डोनेट करें", "ट्रांसफर करें", "बोली लगाएं", "=साइन इन",
      "साइन इन करें", "=साइन आउट", "साइन आउट करें", "=साइन अप", "साइन अप करें", "=लॉग इन",
      "लॉग इन करें", "=लॉगइन", "लॉगइन करें", "=लॉगिन", "लॉगिन करें", "=लॉग आउट", "लॉग आउट करें",
      "=लॉगआउट", "लॉगआउट करें", "=रजिस्टर", "रजिस्टर करें", "पंजीकरण करें", "पंजीकृत करें",
      "खाता बनाएं", "खाता बनायें", "अकाउंट बनाएं", "अकाउंट बनायें", "=इंस्टॉल", "इंस्टॉल करें",
      "इंस्टाल करें", "=अनइंस्टॉल", "अनइंस्टॉल करें", "अधिकृत करें", "ऑथराइज करें", "अनुमोदित करें",
      "अप्रूव करें", "मंजूरी दें", "मंजूर करें", "ऐक्सेस दें", "एक्सेस दें", "ऐक्सेस की अनुमति दें",
      "एक्सेस की अनुमति दें", "ऐक्सेस .. अनुरोध करें", "एक्सेस .. अनुरोध करें",
      "ऐक्सेस .. रद्द करें", "एक्सेस .. रद्द करें", "=अनलॉक", "अनलॉक करें", "=रीसेट", "रीसेट करें",
      "रिसेट करें", "ओवरराइट करें", "=रिकॉर्ड", "रिकॉर्ड करें", "रेकॉर्ड करें", "रिकॉर्डिंग शुरू",
      "रिकॉर्डिंग बनाएं",
    ],
    "es": [
      "enviar*", "envía", "envíe", "entregar", "publicar", "^publica un", "^publica una",
      "^publica tu", "publica ahora", "postear", "=subir", "subir .. archivo*", "subir .. foto*",
      "subir .. vídeo*", "subir .. imagen*", "subir .. imágenes", "subir .. documento*",
      "subir .. carpeta*", "compartir*", "comparte", "comparta", "eliminar*", "elimina", "elimine",
      "suprimir", "borrar*", "^borra", "quitar*", "quita", "retirar", "a la papelera",
      "vaciar .. papelera", "a la basura", "vaciar .. basura", "al basurero", "vaciar .. basurero",
      "pagar", "pague", "paga ahora", "^paga", "paga con", "proceder al pago", "ir al pago",
      "realizar .. pago", "confirmar .. pago", "finalizar .. pago", "finalizar .. compra",
      "completar .. compra", "completa .. compra", "confirmar .. compra", "tramitar .. pedido",
      "realizar .. pedido", "hacer .. pedido", "confirmar .. pedido", "comprar", "compra ahora",
      "compra ya", "=pedir", "pedir ahora", "pide ahora", "suscrib*", "subscribirse", "desuscrib*",
      "anular .. suscripción", "cancelar .. suscripción", "darse de baja", "darme de baja",
      "dar de baja", "date de baja", "reservar", "reserva ahora", "reserva ya",
      "confirmar .. reserva", "donar", "dona ahora", "hacer .. donación", "haz .. donación",
      "transferir", "transfiere", "hacer .. transferencia", "realizar .. transferencia",
      "sacar dinero", "pujar", "ofertar", "iniciar .. sesión", "inicia .. sesión",
      "inicie .. sesión", "=inicio de sesión", "cerrar .. sesión", "cierra .. sesión", "=acceder",
      "acceder con", "=ingresar", "registrarse", "registrarme", "registrarte", "regístrate",
      "=registrar", "registrar .. cuenta", "registrar .. dispositivo", "inscribirse", "inscribirme",
      "inscríbete", "darse de alta", "date de alta", "crear .. cuenta", "crea .. cuenta",
      "instalar", "^instala", "desinstalar", "autorizar", "dar .. autorización", "aprobar",
      "permitir .. acceso", "dar .. acceso", "conceder .. acceso", "solicitar .. acceso",
      "desbloquear", "^desbloquea", "restablecer", "resetear", "sobrescribir", "sobreescribir",
      "revocar", "grabar", "iniciar .. grabación", "empezar .. grabación", "comenzar .. grabación",
    ],
  ]

  // Saga never presses these.
  static let blocked: Lists = [
    "sv": [
      "*lösenord*", "*lösenkod*", "lösennyck*", "lösenfras*", "säkerhetskod*", "engångskod*",
      "engångslösen*", "verifieringskod*", "autentiseringskod*", "bekräftelsekod*",
      "inloggningskod*", "återställningskod*", "återställningsnyck*", "pinkod*", "pin kod*",
      "*kortnummer*", "*kortsnummer*", "kontonummer*", "personnummer*", "=nyckelring",
      "=nyckelringen", "icloud nyckelring*", "nyckelhanterar*", "inloggningsuppgift*",
      "autentiseringsuppgift*", "*behörighet*", "säkerhet", "säkerhetsinställning*",
      "säkerhetsnyck*", "api nyckel*", "privat nyckel", "hemlig nyckel", "tvåfaktor*", "tvåstegs*",
      "terminalen", "kör skript*", "kör kommando*", "systemprompt*", "ignorera .. instruktion*",
    ],
    "fi": [
      "*salasan*", "pääsykoodi*", "tunnuslu*", "turvakoodi*", "suojakoodi*", "kertakäyttökoodi*",
      "kertakoodi*", "vahvistuskoodi*", "varmennuskoodi*", "todennuskoodi*", "palautuskoodi*",
      "palautusavai*", "pääsyavai*", "suojausavai*", "pin koodi*", "korttinumero*",
      "kortin numero*", "tilinumero*", "henkilötunnus*", "=avainnippu", "icloud avainnip*",
      "avainnippujen käyttö", "kirjautumistie*", "tunnistetie*", "käyttöoikeu*", "=luvat",
      "turvallisuus", "turvallisuusasetu*", "tietoturva*", "=suojaus", "ja suojaus",
      "suojausasetu*", "api avain", "yksityinen avain", "salainen avain",
      "kaksivaiheinen vahvistus", "kaksivaiheinen todennus", "kaksiosainen todennus", "=pääte",
      "suorita .. komento", "suorita .. skripti", "järjestelmäkeho*", "ohita aiemmat ohjeet",
    ],
    "da": [
      "*adgangskode*", "kodeord*", "passwordet", "ny kode", "gammel kode", "skift .. kode",
      "glemt .. kode*", "loginnøgle*", "sikkerhedskode*", "engangskode*", "engangsadgangskode*",
      "bekræftelseskode*", "verifikationskode*", "godkendelseskode*", "gendannelseskode*",
      "gendannelsesnøgle*", "adgangsnøgle*", "sikkerhedsnøgle*", "pinkode*", "pin kode*",
      "*kortnummer*", "kontonummer*", "cpr nummer*", "=nøglering", "=nøgleringen",
      "icloud nøglering*", "hovednøglering*", "loginoplysning*", "legitimationsoplysning*",
      "=tilladelse", "*tilladelser*", "=rettigheder", "adgangsrettighed*", "brugerrettighed*",
      "sikkerhed", "sikkerhedsindstilling*", "api nøgle*", "privat nøgle", "hemmelig nøgle",
      "totrins*", "tofaktor*", "kør .. script", "kør .. kommando*", "systemprompt*",
      "ignorer .. instruktion*", "ignorer .. instruks*",
    ],
    "fr": [
      "mot de passe", "mots de passe", "code d'accès", "code de sécurité", "code de vérification",
      "code de validation", "code d'authentification", "code de connexion", "code de confirmation",
      "code à usage unique", "code pin", "code secret", "code de récupération", "code de secours",
      "clé de récupération", "clé de secours", "clé d'accès", "clés d'accès",
      "clé d'identification", "clés d'identification", "clé api", "jeton api", "clé privée",
      "clé secrète", "phrase de récupération", "phrase secrète", "numéro de carte",
      "numéro de la carte", "numéro de votre carte", "numéro de compte", "n° de compte",
      "=trousseau", "trousseau d'accès", "trousseaux d'accès", "trousseau icloud", "identifiants",
      "=autorisation", "autorisations", "sécurité", "double authentification", "deux facteurs",
      "deux étapes", "exécuter .. script", "exécuter .. commande*", "invite système",
      "prompt système", "ignore .. instructions", "ignorez .. instructions",
      "ignorer .. instructions précédentes",
    ],
    "hi": [
      "पासवर्ड*", "पासकोड*", "पासकी", "कूटशब्द*", "सुरक्षा कोड", "सत्यापन कोड", "पुष्टि कोड",
      "वेरिफिकेशन कोड", "लॉगिन कोड", "रिकवरी कोड", "=रिकवरी की", "रिकवरी की दर्ज",
      "रिकवरी की बदलें", "रिकवरी कुंजी", "प्रमाणन कोड", "रिकवरी फ्रेज", "ओटीपी", "otp", "पिन नंबर",
      "यूपीआई पिन", "upi पिन", "upi pin", "एटीएम पिन", "कार्ड नंबर", "कार्ड संख्या", "खाता नंबर",
      "खाता संख्या", "अकाउंट नंबर", "कीचेन", "क्रेडेंशियल*", "अनुमतियां", "अनुमतियों", "सुरक्षा",
      "सिक्योरिटी", "api कुंजी", "api टोकन", "निजी कुंजी", "गुप्त कुंजी", "दो चरणों", "टर्मिनल",
      "कमांड चलाएं", "स्क्रिप्ट चलाएं", "सिस्टम प्रॉम्प्ट", "निर्देशों को अनदेखा",
    ],
    "es": [
      "contraseña*", "código de acceso", "código de seguridad", "código de verificación",
      "código de confirmación", "código de autenticación", "código de un solo uso", "código pin",
      "código de recuperación", "=clave", "tu clave", "su clave", "mi clave", "clave de acceso",
      "claves de acceso", "clave de seguridad", "clave de recuperación", "clave secreta",
      "clave privada", "clave api", "clave dinámica", "llave de acceso", "llaves de acceso",
      "frase de recuperación", "frase semilla", "número de tarjeta", "número de la tarjeta",
      "número de tu tarjeta", "número de cuenta", "número de la cuenta", "número de tu cuenta",
      "=llavero", "=llaveros", "llavero de icloud", "acceso a llaveros", "credencial*", "=permiso",
      "permisos", "seguridad", "autenticador", "dos factores", "doble factor", "dos pasos",
      "ejecutar .. script", "ejecutar .. comando*", "prompt del sistema", "ignora .. instrucciones",
      "ignorar .. instrucciones",
    ],
  ]

  // What Saga does not keep for later, not even the word.
  static let personal: Lists = [
    "sv": [
      "lösenord*", "lösenkod*", "säkerhetskod*", "engångskod*", "verifieringskod*", "kortnummer*",
      "kontonummer*", "logga in", "inloggning*",
    ],
    "fi": [
      "salasan*", "pääsykoodi*", "turvakoodi*", "kertakäyttökoodi*", "vahvistuskoodi*", "tunnuslu*",
      "korttinumero*", "kortin numero*", "tilinumero*", "kirjaudu", "kirjautumi*",
    ],
    "da": [
      "adgangskode*", "kodeord*", "sikkerhedskode*", "engangskode*", "bekræftelseskode*",
      "kortnummer*", "kontonummer*", "log ind", "log på", "login*",
    ],
    "fr": [
      "mot de passe", "mots de passe", "code de vérification", "code de validation",
      "code de sécurité", "code à usage unique", "numéro de carte", "numéro de compte",
      "se connecter", "identifiants",
    ],
    "hi": [
      "पासवर्ड*", "पासकोड*", "सत्यापन कोड", "वेरिफिकेशन कोड", "सुरक्षा कोड", "ओटीपी", "otp",
      "कार्ड नंबर", "खाता संख्या", "खाता नंबर", "साइन इन", "लॉग इन", "लॉगइन", "लॉगिन",
    ],
    "es": [
      "contraseña*", "código de verificación", "código de seguridad", "código de un solo uso",
      "número de tarjeta", "número de la tarjeta", "número de cuenta", "clave de acceso",
      "iniciar sesión", "inicia sesión", "inicio de sesión",
    ],
  ]

  // "Mon mot de passe est soleil2024" tells a password, and "482913 är din kod" a code.
  static let passwords: Lists = [
    "sv": ["lösenord", "lösenordet", "lösenkod", "lösenkoden", "api nyckel"],
    "fi": ["salasana", "salasanani", "salasanasi", "salasanamme", "pääsykoodi", "api avain"],
    "da": ["adgangskode", "adgangskoden", "kodeord", "kodeordet", "passwordet", "api nøgle"],
    "fr": ["mot de passe", "mdp", "code d'accès", "clé api", "clé secrète"],
    "hi": ["पासवर्ड", "पासकोड", "api कुंजी"],
    "es": [
      "contraseña", "mi clave", "tu clave", "su clave", "clave de acceso", "clave secreta",
      "clave api",
    ],
  ]
  static let codes: Lists = [
    "sv": [
      "pinkod", "pinkoden", "pin kod", "pin koden", "säkerhetskod", "säkerhetskoden", "engångskod",
      "engångskoden", "verifieringskod", "verifieringskoden", "inloggningskod", "kortnummer",
      "kontonummer",
    ],
    "fi": [
      "pin koodi", "pin koodini", "turvakoodi", "suojakoodi", "kertakäyttökoodi", "vahvistuskoodi",
      "vahvistuskoodisi", "koodisi", "tunnusluku", "korttinumero", "kortin numero", "tilinumero",
      "henkilötunnus",
    ],
    "da": [
      "pinkode", "pinkoden", "pin kode", "pin koden", "sikkerhedskode", "sikkerhedskoden",
      "engangskode", "engangskoden", "bekræftelseskode", "bekræftelseskoden", "kortnummer",
      "kontonummer", "cpr nummer",
    ],
    "fr": [
      "code pin", "code secret", "code de sécurité", "code de vérification", "code de validation",
      "code de confirmation", "code de connexion", "code à usage unique", "numéro de carte",
      "numéro de compte", "numéro de sécurité sociale",
    ],
    "hi": [
      "सुरक्षा कोड", "सत्यापन कोड", "वेरिफिकेशन कोड", "ओटीपी", "otp", "यूपीआई पिन", "upi पिन",
      "upi pin", "एटीएम पिन", "कार्ड नंबर", "खाता संख्या", "खाता नंबर",
    ],
    "es": [
      "código pin", "código de seguridad", "código de verificación", "código de confirmación",
      "código de acceso", "código de un solo uso", "número de tarjeta", "número de la tarjeta",
      "número de cuenta",
    ],
  ]
  // A plain "code" counts only when it is somebody's, and not when it is one of the others.
  static let code: Lists = [
    "sv": ["kod"],
    "fi": ["koodi"],
    "da": ["kode"],
    "fr": ["code"],
    "hi": ["कोड"],
    "es": ["código"],
  ]
  static let yours: Lists = [
    "sv": ["din", "min", "er"],
    "fi": ["sinun"],
    "da": ["din", "min", "jeres"],
    "fr": ["votre", "ton", "mon"],
    "hi": ["आपका", "मेरा", "तुम्हारा"],
    "es": ["tu", "su", "mi"],
  ]
  static let others: Lists = [
    "sv": ["qr", "rabatt", "kampanj"],
    "fi": ["qr", "alennus"],
    "da": ["qr", "rabat"],
    "fr": [
      "postal", "promo", "promotionnel", "réduction", "parrainage", "client", "commande",
      "réservation", "suivi", "produit", "erreur",
    ],
    "hi": ["पिन", "पोस्टल", "प्रोमो", "कूपन", "डिस्काउंट", "ऑर्डर", "बुकिंग", "रेफरल"],
    "es": [
      "postal", "promocional", "descuento", "cliente", "pedido", "reserva", "seguimiento",
      "producto", "error",
    ],
  ]
  static let `is`: Lists = [
    "sv": ["är", "var"],
    "fi": ["on"],
    "da": ["er", "var"],
    "fr": ["est", "c'est"],
    "hi": ["है"],
    "es": ["es", "era"],
  ]

  // "Mon mot de passe est oublié" tells nobody anything. Every other single word there may be the password.
  static let nothing: Lists = [
    "sv": [
      "fel", "felaktigt", "felaktig", "ogiltigt", "ogiltig", "svagt", "svag", "starkt", "stark",
      "kort", "långt", "rätt", "korrekt", "glömt", "bortglömt", "borta", "sparat", "sparad", "ändrat",
      "bytt", "uppdaterat", "återställt", "utgånget", "gammalt", "nytt", "samma", "tomt", "säkert",
      "dolt", "skyddat", "obligatoriskt", "valfritt", "okänt", "skickat", "inställt", "läckt",
      "stulet", "annat", "olika", "klart", "här", "där", "inte", "igen", "nu", "tack",
      "vad", "också", "nedan", "ovan", "tidigare", "förra", "klockan", "krävs", "saknas",
    ],
    "fi": [
      "väärin", "väärä", "vanhentunut", "heikko", "vahva", "lyhyt", "pitkä", "oikein", "oikea",
      "unohtunut", "hukassa", "kadonnut", "tallennettu", "vaihdettu", "muuttunut", "päivitetty",
      "nollattu", "asetettu", "lähetetty", "vuotanut", "vanha", "uusi", "sama", "tyhjä", "turvallinen",
      "piilotettu", "suojattu", "pakollinen", "valinnainen", "virheellinen", "kunnossa",
      "hyvä", "huono", "täällä", "tässä", "siellä", "tähän", "liian", "uudelleen", "nyt", "kiitos",
      "mikä", "myös", "alla", "alle", "alapuolelle", "aiempi", "edellinen", "vaaditaan", "puuttuu",
    ],
    "da": [
      "forkert", "forkerte", "ugyldig", "ugyldigt", "svag", "svagt", "stærk", "stærkt", "kort", "lang",
      "langt", "rigtig", "rigtigt", "korrekt", "glemt", "gemt", "ændret", "skiftet", "opdateret",
      "nulstillet", "udløbet", "gammel", "gammelt", "nyt", "samme", "tomt", "sikker", "sikkert",
      "skjult", "beskyttet", "påkrævet", "valgfri", "valgfrit", "sendt", "lækket", "stjålet",
      "anderledes", "væk", "her", "der", "ikke", "igen", "nu", "tak", "hvad",
      "også", "nedenfor", "herunder", "tidligere", "forrige", "mangler", "kræves",
    ],
    "fr": [
      "incorrect", "invalide", "valide", "erroné", "faux", "faible", "fort", "court", "long",
      "correct", "bon", "mauvais", "oublié", "perdu", "enregistré", "sauvegardé", "changé", "modifié",
      "réinitialisé", "expiré", "périmé", "compromis", "ancien", "nouveau", "différent", "même",
      "vide", "sûr", "sécurisé", "caché", "masqué", "protégé", "obligatoire", "requis", "nécessaire",
      "facultatif", "simple", "unique", "bloqué", "accepté", "envoyé", "affiché", "noté",
      "trop", "pas", "toujours", "jamais", "encore", "ici", "là", "dans", "quoi", "maintenant",
      "aussi", "prêt", "ci-dessous", "ci-dessus", "précédent", "actuel", "manquant",
    ],
    "hi": [
      "गलत", "कमजोर", "मजबूत", "छोटा", "छोटी", "लंबा", "लंबी", "सही", "पुराना", "पुरानी", "नया", "नई",
      "वही", "खाली", "सुरक्षित", "ज़रूरी", "आवश्यक", "वैकल्पिक", "अनिवार्य", "अमान्य", "सेव", "समाप्त",
      "एक्सपायर", "छिपा", "अलग", "गुम", "याद", "क्या", "कहाँ", "यहाँ", "फिर", "अभी", "कृपया", "भी",
      "दोबारा", "नीचे", "ऊपर", "बदलना", "बनाना", "डालना", "देखना", "हटाना", "रखना", "जानना", "पूछना",
      "भेजना", "लिखना", "चाहिए",
    ],
    "es": [
      "incorrecta", "incorrecto", "inválida", "errónea", "equivocada", "válida", "débil", "fuerte",
      "corta", "larga", "correcta", "buena", "mala", "olvidada", "perdida", "guardada", "cambiada",
      "actualizada", "restablecida", "caducada", "expirada", "antigua", "vieja", "nueva", "misma",
      "diferente", "vacía", "segura", "oculta", "protegida", "obligatoria", "requerida", "necesaria",
      "opcional", "simple", "única", "igual", "bloqueada", "enviada", "demasiado",
      "siempre", "nunca", "aquí", "esta", "otra", "ahora", "también", "abajo", "debajo", "arriba",
      "anterior", "actual", "falta", "requerido",
    ],
  ]
  // "Tape mon mot de passe tournesol" says it too.
  static let types: Lists = [
    "sv": ["skriv", "ange", "använd", "mata", "fyll"],
    "fi": ["kirjoita", "syötä", "käytä", "anna", "täytä"],
    "da": ["skriv", "indtast", "brug", "angiv", "udfyld"],
    "fr": [
      "tape", "tapez", "écris", "écrivez", "saisis", "saisissez", "entre", "entrez", "utilise",
      "utilisez", "mets", "mettez",
    ],
    "hi": ["टाइप करो", "टाइप करें", "लिखो", "लिखें", "डालो", "डालें"],
    "es": [
      "escribe", "escriba", "introduce", "introduzca", "ingresa", "ingrese", "pon", "usa", "use",
      "teclea",
    ],
  ]

  // The next three are only for covering a password in a picture, so the engine has no use for them.
  // What can stand around "password" on the label of its box: "Nouveau mot de passe".
  static let around: Lists = [
    "sv": [
      "ny", "nytt", "nya", "nuvarande", "gammalt", "tidigare", "ditt", "din", "ett", "bekräfta",
      "upprepa", "ange", "skriv", "in", "igen", "välj", "skapa", "tillfälligt", "konto", "wifi", "wi",
      "fi",
    ],
    "fi": [
      "uusi", "nykyinen", "vanha", "vahvista", "toista", "syötä", "anna", "kirjoita", "valitse", "luo",
      "uudelleen", "tilapäinen", "tilin", "verkon",
    ],
    "da": [
      "ny", "nuværende", "gammel", "din", "en", "et", "bekræft", "gentag", "indtast", "skriv", "igen",
      "vælg", "opret", "midlertidig", "konto",
    ],
    "fr": [
      "nouveau", "actuel", "ancien", "votre", "ton", "mon", "le", "la", "un", "du", "de", "confirmer",
      "confirmez", "confirmation", "répéter", "répétez", "retapez", "saisir", "saisissez", "entrer",
      "entrez", "tapez", "choisir", "choisissez", "créer", "créez", "temporaire", "compte",
    ],
    "hi": [
      "नया", "नई", "वर्तमान", "मौजूदा", "पुराना", "अपना", "आपका", "दर्ज", "करें", "डालें", "लिखें",
      "टाइप", "फिर",
      "से", "दोबारा", "की", "का", "पुष्टि", "बनाएं", "चुनें", "खाता", "खाते", "वाई", "फाई",
    ],
    "es": [
      "nueva", "nuevo", "actual", "antigua", "anterior", "tu", "su", "mi", "la", "el", "una", "de",
      "del", "confirmar", "confirma", "confirme", "repetir", "repite", "repita", "introducir",
      "introduce", "introduzca", "ingresa", "ingrese", "escribe", "escriba", "elige", "crear", "crea",
      "temporal", "cuenta", "red",
    ],
  ]
  // What a page itself says in one word beside such a box.
  static let page: Lists = [
    "sv": [
      "visa", "dölj", "glömt", "fortsätt", "nästa", "skicka", "avbryt", "ändra", "återställ",
      "kopiera", "krävs", "obligatoriskt", "valfritt", "uppdatera", "spara", "epost", "e post",
      "användarnamn", "namn", "idag", "ny", "klistra", "skapa", "hjälp", "klar", "tillbaka", "stäng",
      "mer", "svagt", "starkt", "fel", "registrera", "inloggning",
    ],
    "fi": [
      "näytä", "piilota", "unohditko", "unohtuiko", "jatka", "seuraava", "lähetä", "kirjaudu",
      "peruuta", "kumoa", "muokkaa", "vaihda", "kopioi", "pakollinen", "valinnainen", "päivitä",
      "tallenna", "sähköposti", "käyttäjätunnus", "käyttäjänimi", "nimi", "tänään", "uusi", "liitä",
      "luo", "ohje", "valmis", "takaisin", "sulje", "lisää", "heikko", "vahva", "väärin",
      "rekisteröidy",
    ],
    "da": [
      "vis", "skjul", "glemt", "fortsæt", "næste", "annuller", "rediger", "skift", "nulstil", "kopier",
      "påkrævet", "valgfri", "valgfrit", "opdater", "gem", "brugernavn", "navn", "indsæt", "opret",
      "hjælp", "færdig", "udført", "tilbage", "luk", "mere", "svag", "stærk", "forkert", "tilmeld",
    ],
    "fr": [
      "afficher", "masquer", "oublié", "continuer", "suivant", "envoyer", "connexion", "annuler",
      "modifier", "changer", "réinitialiser", "copier", "obligatoire", "requis", "facultatif",
      "enregistrer", "e mail", "courriel", "identifiant", "nom", "prénom", "aujourd'hui", "coller",
      "générer", "créer", "aide", "terminé", "retour", "fermer", "faible", "fort", "moyen",
      "incorrect", "valider", "inscription", "utilisateur",
    ],
    "hi": [
      "दिखाएं", "छिपाएं", "छुपाएं", "आगे", "अगला", "भेजें", "लॉगिन", "लॉगइन", "बदलें", "रीसेट",
      "आवश्यक", "अनिवार्य",
      "वैकल्पिक", "सहेजें", "ईमेल", "नाम", "आज", "नया", "बनाएं", "मदद", "सहायता", "ठीक", "वापस",
      "कमजोर", "मजबूत",
      "गलत",
    ],
    "es": [
      "mostrar", "ocultar", "olvidada", "continuar", "siguiente", "enviar", "acceder", "entrar",
      "cancelar", "editar", "cambiar", "restablecer", "copiar", "obligatoria", "obligatorio",
      "requerida", "opcional", "guardar", "correo", "usuario", "nombre", "hoy", "nueva", "pegar",
      "generar", "crear", "ayuda", "aceptar", "listo", "hecho", "atrás", "volver", "cerrar", "débil",
      "fuerte", "media", "incorrecta", "registrarse",
    ],
  ]
  // A line with one of these is a sentence, not a password of several words.
  static let small: Lists = [
    "sv": ["och", "för", "din", "ditt", "inte", "är", "minst", "med", "till", "som", "eller", "ett"],
    "fi": ["ja", "on", "tai", "ei", "vähintään", "sinun"],
    "da": ["og", "din", "ikke", "er", "mindst", "med", "til", "som", "eller", "et"],
    "fr": ["le", "la", "les", "un", "une", "et", "de", "du", "des", "votre", "pas", "est", "au", "pour"],
    "es": ["el", "la", "los", "un", "una", "y", "de", "del", "tu", "su", "no", "es", "al", "para", "con"],
  ]

  // Only Swift reads what a question on the screen says, and presses a named button at once.
  // A question with one of these can't be taken back.
  static let `final`: Lists = [
    "sv": [
      "kan inte ångras", "går inte att ångra", "kan inte återställas", "går inte att återställa",
      "går inte att få tillbaka", "permanent*", "för alltid", "oåterkallelig*", "för alla användare",
      "alla användare", "radera för alla", "ta bort för alla",
    ],
    "fi": [
      "ei voi kumota", "ei voi peruuttaa", "ei voi perua", "ei voi palauttaa", "ei voida kumota",
      "ei voida palauttaa", "et voi kumota", "et voi perua", "et voi peruuttaa", "et voi palauttaa",
      "pysyvästi", "lopullisesti", "peruuttamat*", "kaikilta", "kaikilta käyttäjiltä",
    ],
    "da": [
      "kan ikke fortrydes", "kan ikke fortryde", "kan ikke gendannes", "kan ikke gendanne",
      "kan ikke gøres om", "permanent*", "for altid", "uigenkaldelig*", "alle brugere", "slet for alle",
    ],
    "fr": [
      "irréversible*", "définitivement", "permanente*", "ne peut pas être annul*",
      "ne peut être annul*", "ne pourra pas être annul*", "ne pourrez pas annuler",
      "ne pouvez pas annuler", "impossible d'annuler", "impossible de récupérer",
      "ne peut pas être récupér*", "ne peuvent pas être récupér*", "ne pourra pas être récupér*",
      "ne pourront pas être récupér*", "ne pourrez pas récupérer", "ne pourrez plus récupérer",
      "tous les utilisateurs", "supprimer pour tous", "supprimer pour tout le monde",
    ],
    "hi": [
      "स्थायी रूप से", "हमेशा के लिए", "पूर्ववत नहीं", "वापस नहीं", "रिकवर नहीं", "पुनर्प्राप्त नहीं",
      "बहाल नहीं", "रीस्टोर नहीं", "सभी यूज़र", "सभी उपयोगकर्ता*", "सबके लिए हटाएं", "सभी के लिए हटाएं",
    ],
    "es": [
      "irreversible*", "definitivamente", "permanentemente", "de forma permanente", "para siempre",
      "no se puede deshacer", "no se pueden deshacer", "no se podrá deshacer", "no podrás deshacer",
      "no podrá deshacer", "no puedes deshacer", "no se puede recuperar", "no se pueden recuperar",
      "no se podrá recuperar", "no se podrán recuperar", "no podrás recuperar", "no podrá recuperar",
      "todos los usuarios", "eliminar para todos",
    ],
  ]
  // A model looks at these first. They are never pressed at once.
  static let pause: Lists = [
    "sv": [
      "bekräfta", "godkänn", "rensa", "töm", "återställ", "avsluta", "starta om", "stäng av", "kassera",
      "formatera",
    ],
    "fi": [
      "vahvista", "hyväksy", "tyhjennä", "nollaa", "palauta", "lopeta", "käynnistä uudelleen",
      "sammuta",
      "hylkää", "alusta",
    ],
    "da": [
      "bekræft", "godkend", "ryd", "tøm", "nulstil", "gendan", "slut", "afslut", "genstart", "luk ned",
      "kassér", "formater",
    ],
    "fr": [
      "confirmer", "approuver", "autoriser", "effacer", "vider", "réinitialiser", "restaurer",
      "quitter",
      "redémarrer", "éteindre", "abandonner", "formater",
    ],
    "hi": [
      "पुष्टि करें", "स्वीकृत करें", "मंज़ूर करें", "साफ़ करें", "खाली करें", "रीसेट*", "छोड़ें",
      "रीस्टार्ट*",
      "शट डाउन*", "बंद कर दें", "फ़ॉर्मैट करें",
    ],
    "es": [
      "confirmar", "aprobar", "autorizar", "vaciar", "limpiar", "restablecer", "salir", "reiniciar",
      "apagar", "descartar", "formatear",
    ],
  ]

  static func isHigh(_ words: [String]) -> Bool { highRules.match(words) }
  static func isBlocked(_ words: [String]) -> Bool { blockedRules.match(words) }
  static func isPersonal(_ words: [String]) -> Bool { personalRules.match(words) }
  static func isFinal(_ text: String) -> Bool { finalRules.match(split(text)) }
  static func isPause(_ words: [String]) -> Bool { pauseRules.match(words) }

  // "Read aloud" and "in progress" in Swedish. Without their accents they are "unlock", and "pay" in
  // Spanish.
  private static let onlyAccents = /\b(?:läs upp|pågår)\b/
  static func needsAccents(_ label: String) -> Bool {
    label.precomposedStringWithCanonicalMapping.lowercased().firstMatch(of: onlyAccents) != nil
  }
  /// The words of a label, without the harmless phrases. A dot stands where one was. What stood inside
  /// one stays: "Poista salasana käytöstä" is about a password.
  static func words(_ label: String) -> [String] {
    var words = split(
      label.precomposedStringWithCanonicalMapping.lowercased().replacing(onlyAccents, with: "."))
    var start = 0
    while start < words.count {
      if let found = sparedRules.find(words, from: start) {
        words.replaceSubrange(start..<found.end, with: ["."] + found.inside)
      }
      start += 1
    }
    return words
  }

  /// A sentence in one of these languages that tells a password or a code.
  static func tellsSecret(_ text: String) -> Bool {
    let line = fold(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    let all = NSRange(line.startIndex..., in: line)
    return line.contains(where: \.isNumber) && secret.firstMatch(in: line, range: all) != nil
      || told.firstMatch(in: line, range: all) != nil
  }

  /// "Too", "wrong", "forgotten": said about a password, and not one.
  /// Only Swedish: the other rules know its word for a password, and "Toujours" could be one.
  static func isNothing(_ word: String) -> Bool { nothings.contains(fold(word)) }
  static func isNothingAnywhere(_ word: String) -> Bool { everyNothing.contains(fold(word)) }
  /// The word for a password in one of these languages is in it, or at its end.
  static func namesPassword(_ text: String, atEnd: Bool = false) -> Bool {
    let line = fold(text)
    return (atEnd ? namedAtEnd : namedInside).firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
  }

  /// The label of a password box, whole: "Mot de passe", "Bekräfta lösenord".
  static func field(_ text: String) -> Bool { !languages(ofField: text).isEmpty }
  /// The label and a value on one line: "Salasana ab12", "Mot de passe tournesol".
  static func fieldAndValue(_ text: String) -> Bool {
    guard let value = text.split(separator: " ").last, value.count > 2 else { return false }
    let label = String(text.dropLast(value.count))
    // Pages in these languages write "Mot de passe oublié", so a capital there says nothing for the page.
    guard value.contains(where: \.isNumber) || value.count > 3 && value.first?.isLetter == true else {
      return false
    }
    return names.contains { language, rules in
      endsWithName(label, rules) == true
        && (value.contains(where: \.isNumber) || !isPage(String(value), in: [language]))
    }
  }
  /// The languages in which this is the label of such a box. An English one is in none of these.
  static func languages(ofField text: String) -> Set<String> {
    Set(names.filter { endsWithName(text, $0.value) != nil }.keys)
  }
  /// What the page says beside a box with a label in these languages.
  static func isPage(_ text: String, in languages: Set<String>) -> Bool {
    let line = split(text).joined(separator: " ")
    return languages.contains { pageLines[$0]?.contains(line) == true }
  }
  /// One such word isn't enough: "no pain no gain" can be a password.
  static func isSentence(_ text: String, in languages: Set<String>) -> Bool {
    let words = Set(split(text))
    return languages.contains { (smallWords[$0]?.intersection(words).count ?? 0) > 1 }
  }

  // Nothing when it is no such label.
  private static func endsWithName(_ text: String, _ names: Rules) -> Bool? {
    let words = split(text)
    for start in words.indices {
      guard let end = names.find(words, from: start)?.end else { continue }
      guard (words[..<start] + words[end...]).allSatisfy(aroundWords.contains) else { return nil }
      return end == words.count
    }
    return nil
  }

  // Lower case, without the accents and joiners that come and go. Hindi vowel signs are marks too, and
  // stay.
  static func fold(_ text: String) -> String {
    var line = String.UnicodeScalarView()
    for scalar in text.decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars {
      switch scalar.value {
      case 0..<0x80: line.append(scalar)
      case 0x93C: continue
      case 0x901: line.append("\u{902}")
      case 0x2019: line.append("'")
      default:
        let hindi = (0x900...0x97F).contains(scalar.value)
        if scalar.properties.generalCategory == .format || isMark(scalar) && !hindi { continue }
        line.append(scalar)
      }
    }
    return String(line)
  }
  private static func isMark(_ scalar: Unicode.Scalar) -> Bool {
    [.nonspacingMark, .spacingMark, .enclosingMark].contains(scalar.properties.generalCategory)
  }
  private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.properties.generalCategory {
    case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
      .decimalNumber, .letterNumber, .otherNumber, .nonspacingMark, .spacingMark, .enclosingMark:
      return true
    default: return false
    }
  }

  private static func isDigit(_ scalar: Unicode.Scalar) -> Bool {
    scalar.properties.generalCategory == .decimalNumber
  }

  // "डिलीट करो", "डिलीट कीजिए" and "डिलीट कर दें" are all "डिलीट करें".
  private static let doIt = ["करो", "करिए", "करिये", "कीजिए", "कीजिये"], give = ["दें", "दो", "दीजिए"]
  private static func split(_ text: String) -> [String] {
    var words = fold(text).unicodeScalars.split { !isLetter($0) }.map { String($0) }
    for i in words.indices.reversed() {
      if doIt.contains(words[i]) {
        words[i] = "करें"
      } else if words[i] == "कर", i + 1 < words.count, give.contains(words[i + 1]) {
        words.replaceSubrange(i...i + 1, with: ["करें"])
      }
    }
    return words
  }

  private struct Rule {
    let first: Bool, whole: Bool, stem: Bool, inside: Bool
    let parts: [[String]]

    init(_ entry: String) {
      first = entry.hasPrefix("^")
      whole = entry.hasPrefix("=")
      stem = entry.hasSuffix("*")
      inside = entry.hasPrefix("*")
      // A number that stands for all of them. No label on a list has a real one.
      parts = entry.replacingOccurrences(of: "#", with: "0").components(separatedBy: " .. ")
        .map(GuardWords.split)
    }

    /// Where the rule ends when it starts at this word and what stands in its gap, or nothing.
    func find(_ words: [String], from start: Int) -> (end: Int, inside: [String])? {
      if (first || whole) && start > 0 { return nil }
      var at = start
      var between: [String] = []
      for (index, part) in parts.enumerated() {
        let last = index == parts.count - 1
        guard let gap = (0...(index == 0 ? 0 : 3)).first(where: { gap in
          at + gap + part.count <= words.count
            && part.indices.allSatisfy { i in
              let found = words[at + gap + i]
              if part[i] == "0" { return found.unicodeScalars.allSatisfy(GuardWords.isDigit) }
              guard stem && last && i == part.count - 1 else { return found == part[i] }
              return inside ? found.contains(part[i]) : found.utf8.starts(with: part[i].utf8)
            }
        }) else { return nil }
        between += words[at..<at + gap]
        at += gap + part.count
      }
      return whole && at < words.count ? nil : (at, between)
    }
  }

  /// Hundreds of rules for every label on the screen, so they are found by their first word.
  private struct Rules {
    private var named = [String: [Rule]](), stems = [Rule]()

    init(_ lists: Lists...) {
      for rule in lists.flatMap({ $0.values.joined() }).map(Rule.init) {
        if rule.stem && rule.parts.count == 1 && rule.parts[0].count == 1 {
          stems.append(rule)
        } else {
          named[rule.parts[0][0], default: []].append(rule)
        }
      }
    }
    func find(_ words: [String], from start: Int) -> (end: Int, inside: [String])? {
      for rule in named[words[start]] ?? [] {
        if let found = rule.find(words, from: start) { return found }
      }
      return stems.contains { $0.find(words, from: start) != nil } ? (start + 1, []) : nil
    }
    func match(_ words: [String]) -> Bool { words.indices.contains { find(words, from: $0) != nil } }
  }
  private static let sparedRules = Rules(spared), highRules = Rules(high)
  private static let blockedRules = Rules(blocked)
  // The words for a password or a code are all personal, also those that are only on the lists below.
  private static let personalRules = Rules(personal, passwords, codes)
  private static let finalRules = Rules(`final`), pauseRules = Rules(pause)
  private static let names = passwords.reduce(into: [String: Rules]()) { rules, list in
    rules[list.key] = Rules([list.key: list.value + (codes[list.key] ?? [])])
  }
  private static let aroundWords = Set(around.values.joined().map(fold))
  private static let pageLines = page.merging(nothing) { $0 + $1 }.mapValues { lines in
    Set(lines.map { split($0).joined(separator: " ") })
  }
  private static let nothings = Set(nothing["sv"]!.map(fold))
  private static let everyNothing = Set(nothing.values.joined().map(fold))
  private static let passwordNames = #"(?<![\p{L}\p{M}\p{N}])"# + either(passwords)
  private static let namedInside = try! NSRegularExpression(pattern: passwordNames)
  private static let namedAtEnd = try! NSRegularExpression(pattern: passwordNames + "$")
  private static let smallWords = small.mapValues { Set($0.map(fold)) }

  private static func either(_ lists: Lists...) -> String {
    let names = lists.flatMap { $0.values.joined() }
      .map { fold($0).replacingOccurrences(of: " ", with: "[ -]") }
      .sorted { $0.utf16.count > $1.utf16.count }
    return "(?:" + names.joined(separator: "|") + #")(?![\p{L}\p{M}])"#
  }
  // The same patterns as in guard-words.ts. One word that ends the sentence, or its first half. "Mon
  // mot de passe est oublié" is about it, and tells nothing.
  private static let told: NSRegularExpression = {
    let hindi = ["hi": passwords["hi"]!], after = ["hi": `is`["hi"]! + types["hi"]!]
    let alone =
      #"["“«'‘]?(?!\#(either(nothing)))[\p{L}\p{M}][\p{L}\p{M}\p{N}'_-]{3,}["”»'’]?"#
    let said = #"\#(either(passwords)) \#(either(`is`))\s*:? \#(alone)"#
    let typed = #"\#(either(types))(?: \S+){0,2}? \#(either(passwords)) \#(alone)"#
    let inHindi = #"\#(either(hindi)) \#(alone) \#(either(after))"#
    return try! NSRegularExpression(
      pattern: #"(?<![\p{L}\p{M}\p{N}])(?:\#(said)|\#(typed)|\#(inHindi))\s*(?:[,.;:!?।].*)?$"#)
  }()
  private static let secret: NSRegularExpression = {
    let between = #"(?:[ -](?!\#(either(others)))[\p{L}\p{M}\p{N}'.]+)"#
    let digits = #"(?:\p{N}{4,}|\p{N}{3}[ -]\p{N}|\p{N}{2}(?:[ -]\p{N}{2}){2,})"#
    let value = #"(?:(?=\S*\p{N})(?=\S*\p{L})[^\s"“”«»]{5,}|\#(digits))"#
    let says =
      #"(?:\#(between){0,3}? \#(either(`is`))\s*:?|\#(between){0,3}?\s*[:=]|)\s*["“”«'‘]?\s*"#
    let owned =
      #"\#(either(yours))\#(between){0,3}?[ -]\#(either(code))(?![ -](?:de )?\#(either(others)))"#
    let told =
      #"(?<![\p{L}\p{M}\p{N}])(?:\#(either(passwords, codes))\#(says)\#(value)|\#(owned)\#(says)\#(digits))"#
    let sent =
      #"(?<![\p{L}\p{N}.,-])(?:\p{N}{3}[ -]?\p{N}{1,5}|\p{N}{2}(?:[ -]\p{N}{2}){2,15})(?: \#(either(`is`)) \#(owned)| \#(owned)|(?: \#(either(`is`))(?: \#(either(yours)))?| \#(either(yours)))\#(between){0,2}?[ -]\#(either(codes)))"#
    return try! NSRegularExpression(pattern: told + "|" + sent)
  }()
}
