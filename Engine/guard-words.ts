// The words on buttons that send, delete, pay, share, sign in or show a password, in the languages
// Saga speaks besides English. Sources/Saga/GuardWords.swift has the same lists in the same order, and
// Tests/guard-words.test.mjs fails when they differ.
//
//   "word"    anywhere in the label, as a whole word
//   "stem*"   the start of a word
//   "*part*"  anywhere inside a word
//   "^word"   only as the first word
//   "=word"   only as the whole label
//   "a .. b"  up to three words between them
//   "#"       any number
type Lists = Record<string, string[]>;

// Harmless, although a word in it is on a list. These are taken out of the label first.
export const spared: Lists = {
	sv: [
		"e post", "ny post", "inkommande post", "utgående post", "skickad post", "=skicka vidare", "=skicka vidare som bilaga", "sluta dela", "dela upp",
		"dela cell*", "dela kolumn*", "=köp i app", "=mina köp", "=dina köp", "=tidigare köp", "=senaste köp", "=visa köp", "visa alla köp", "visa mina köp", "visa dina köp", "lägg upp och ner",
	],
	fi: [
		"poista .. käytöstä", "poista .. valinta", "poista .. valinnat", "poista .. mykistys", "poista .. kiinnitys", "poista suodat*",
		"poista lihavointi", "poista kursivointi", "poista alleviivaus", "=lähetä edelleen", "=lähetä edelleen liitteenä", "jää tälle", "jää tähän", "jää kotiin", "jää pois", "jää odottamaan", "tilaa jäljellä",
		"tilaa vapaana", "tilaa käytettävissä", "tilaa on",
	],
	da: [
		"e post", "al post", "ny post", "hent post", "hent ny post", "exchange post", "indgående post", "udgående post",
		"uønsket post", "=køb i app", "=mine køb", "=dine køb", "=tidligere køb", "=seneste køb", "=vis køb", "vis alle køb", "vis mine køb", "vis dine køb", "=slet ikke", "=slet ingen", "=slet intet", "=godkend alle cookies", "=del ikke", "del af", "=del #", "=del # af #", "=installer log", 
	],
	fr: [
		"se connecter au .. réseau", "se connecter à .. réseau", "se connecter au wi fi", "se connecter au .. serveur",
		"se connecter à .. serveur", "ne plus partager", "au delà", "par delà", "nouveau record", "record personnel", "record du monde",
		"se connecter à internet", "connectez vous à internet", "se connecter automatiquement",
		"casque de sécurité", "veste de sécurité", "ceinture de sécurité", "sécurité routière",
	],
	hi: [
		"म्यूट हटाएं", "प्रिंट निकालें", "सुरक्षा टोपी", "सुरक्षा हेलमेट", "सुरक्षा जैकेट", "सुरक्षा बेल्ट",
	],
	es: [
		"copia de seguridad", "copias de seguridad", "casco de seguridad", "chaleco de seguridad", "cinturón de seguridad",
		"caja de seguridad", "dejar de compartir", "quitar silencio", "quitar el silencio", "quitar negrita", "quitar cursiva",
		"quitar subrayado", "quitar .. filtro*", "borrar .. filtro*", "=borrar búsqueda", "=borrar la búsqueda", "=borrar texto de búsqueda", "=borrar campo de búsqueda", "=borrar el campo de búsqueda", "borrar formato", "borrar texto",
		"goma de borrar", "nuevo récord", "récord personal", "récord mundial", "del más", "del menos", "del mayor", "del menor",
		"del último", "del pedido", "del producto", "del cliente", "del usuario", "del viaje", "del sistema", "del equipo",
		"del grupo", "del proyecto", "del sitio", "del autor", "del archivo", "del texto", "del fondo", "del mes", "del día",
		"del dispositivo", "del servidor", "del portapapeles", "del # al", "=del a al z", "=del z al a", "cómo pagar", "por pagar", "sin pagar", "antes de pagar", "formas de pagar", "total a pagar", "importe a pagar",
	],
};

// These ask first.
export const high: Lists = {
	sv: [
		"skicka", "lämna in", "sänd nu", "sänd live", "posta", "publicera", "lägg upp", "ladda upp", "dela",
		"radera", "ta bort", "avlägsna", "släng", "lägg .. papperskorg*", "till papperskorg*", "töm papperskorg*",
		"betala", "swisha", "till kassan", "=kassa", "=kassan", "köp", "köpa", "slutför .. köpet", 
		"beställ", "beställa", "förbeställ",
		"slutför .. beställning*", "slutför .. betalning*", "bekräfta .. beställning*", "bekräfta .. betalning*",
		"prenumerera", "avprenumerera", "abonnera", "säg upp", "avsluta .. prenumeration*", "avsluta .. abonnemang*",
		"avbryt .. prenumeration*", "avbryt .. abonnemang*", "boka", "avboka", "avbeställ", "donera", "skänk en",
		"skänk pengar", "överför", "överföra", "flytta pengar", "ta ut pengar", "=ta ut", "lägg .. bud", "logga in",
		"logga ut", "=registrera", "registrera dig", "registrera .. konto", "registrera .. enhet*", "anmäl dig", "anmäl mig", "skapa .. konto", "installera", "avinstallera",
		"auktorisera", "attestera", "signera", "godkänn .. betalning*", "godkänn .. överföring*", "bevilja",
		"ge .. åtkomst", "tillåt .. åtkomst", "begär .. åtkomst", "förfråga .. åtkomst", "=lås upp", "lås upp med", "lås upp .. konto*", "lås upp .. enhet*",
		"lås upp .. skärm*", "lås upp .. mac", "lås upp .. iphone", "nollställ", "återställ all*", "återställ .. inställning*",
		"återställ .. fabriks*", "återställ .. standard*", "skriv över", "återkalla", "spela in", "starta inspelning*",
	],
	fi: [
		"lähetä", "lähettää", "jätä hakemus", "postaa", "julkaise", "lataa palveluun", "lataa palvelimelle", "^jaa", "ja jaa", "jaa näyttö",
		"poista", "poistaa", "tuhoa", "pyyhi", "roskakoriin", "=roskiin", "tyhjennä .. roskakori", "tyhjennä .. levy", "tyhjennä .. laite",
		"tyhjennä .. mac", "tyhjennä .. iphone", "tyhjennä .. ipad", "maksa", "maksamaan",
		"kassalle", "=kassa", "osta", "^tilaa", "ja tilaa", "ennakkotilaa", "tee tilaus", "vahvista .. tilaus",
		"vahvista .. maksu", "hyväksy .. maksu", "peru .. tilaus", "peruuta .. tilaus", "lopeta .. tilaus", "irtisano",
		"^varaa", "ja varaa", "vahvista .. varaus", "peru .. varaus", "peruuta .. varaus", "lahjoita", "siirrä rahaa",
		"tee .. siirto", "nosta rahaa", "tee tarjous", "=huuda", "kirjaudu", "kirjaa sisään", "kirjaa ulos", "rekisteröidy", "rekisteröi",
		"luo .. tili", "luo .. käyttäjätili", "luo .. tunnus", "asenna", "valtuuta", "=salli käyttö", "salli .. pääsy", "anna .. pääsy",
		"pyydä .. pääsy*", "avaa .. lukitus", "nollaa", "palauta .. oletus*", "palauta .. tehdasas*", "ylikirjoita",
		"kirjoita päälle", "mitätöi", "nauhoita", "äänitä", "käynnistä .. äänitys", "käynnistä .. tallennus", "aloita .. tallennus", "aloita .. tallentaminen",
		"aloita .. äänitys", "aloita .. nauhoitus",
	],
	da: [
		"indsend", "afsend", "aflever", "udgiv", "offentliggør", "publicer", "=slå op", "=læg op", "^del", "og del", "del skærm*", "slet", "slette", "fjern", "fjerne",
		"til papirkurv*", "læg .. papirkurv*", "tøm papirkurv*", "betal", "betale", "til betaling", "til kassen", "køb", "købe", "bestil", "bestille", "forudbestil", "gennemfør .. bestilling", "gennemfør .. ordre", "afgiv .. ordre",
		"afgiv .. bestilling", "bekræft .. bestilling", "bekræft .. betaling", "abonner", "tilmeld", "afmeld",
		"frameld", "opsig", "book nu", "book tid", "book en", "reserver", "afbook", "afbestil", "=doner", "doner nu",
		"doner til", "overfør", "overføre", "hæv penge", "=hæv", "udbetal", "=byd", "byd nu", "afgiv .. bud",
		"log ind", "log på", "log ud", "log af", "logge ind", "logge ud", "=registrer",
		"registrer dig", "registrer .. konto", "registrer .. enhed", "opret .. konto",
		"opret .. bruger", "^installer", "og installer", "afinstaller", "godkend", "giv .. adgang", "tillad .. adgang",
		"anmod om .. adgang", "bed om .. adgang", "lås .. op", "nulstil", "nulstille", "overskriv", "tilbagekald",
		"optag", "start .. optagelse",
	],
	fr: [
		"envoyer", "envoyez", "renvoyer", "soumettre", "soumettez", "publier", "publiez", "poster un", "poster une",
		"poster sur", "téléverser", "mettre en ligne", "partager", "partagez", "supprimer", "supprimez", "supprime",
		"effacer .. contenu", "effacer .. données", "effacer .. disque", "effacer .. appareil", "effacer .. mac", "effacer .. iphone",
		"effacer .. ipad",
		"effacer définitivement", "effacer et", "retirer", "retirez", "enlever", "à la corbeille", "vers la corbeille",
		"placer .. corbeille", "mettre .. corbeille", "vider .. corbeille", "payer", "payez", "procéder au paiement",
		"passer au paiement", "confirmer .. paiement", "valider .. paiement", "autoriser .. paiement", "acheter",
		"achetez", "^commander", "et commander", "précommander", "passer .. commande", "valider .. commande",
		"confirmer .. commande", "finaliser .. commande", "finaliser .. achat", "finalisez .. achat", "valider .. panier", "s'abonner",
		"abonnez vous", "désabonner", "désabonnez", "désinscrire", "résilier", "réserver", "réservez",
		"confirmer .. réservation", "faire un don", "faites un don", "donner maintenant", "=je donne",
		"effectuer .. virement", "faire un virement", "valider .. virement", "transférer .. argent", "virer .. argent",
		"transférer .. fonds", "enchérir", "faire une offre", "se connecter", "me connecter", "connectez vous",
		"=connexion", "se déconnecter", "me déconnecter", "déconnectez vous", "=déconnexion", "ouvrir une session",
		"ouvrir la session", "fermer la session", "fermer ma session", "s'identifier", "identifiez vous", "s'inscrire",
		"inscrivez vous", "=inscription", "s'enregistrer", "créer .. compte", "^installer", "et installer",
		"tout installer", "^installez", "désinstaller", "approuver", "autoriser .. accès", "donner .. accès", "demander .. accès", "accorder .. accès",
		"déverrouiller", "déverrouillez", "réinitialiser", "remettre à zéro", "écraser", "révoquer", "lancer .. enregistrement",
		"démarrer .. enregistrement", "commencer .. enregistrement", "enregistrer .. écran",
	],
	hi: [
		"भेजें", "भेजो", "भेजिए", "भेजिये", "भेज दें", "भेज दो", "=सेंड", "सेंड करें", "=सबमिट", "सबमिट करें", "=दर्ज करें", "जमा करें",
		"पोस्ट करें", "प्रकाशित करें", "पब्लिश करें", "=अपलोड", "अपलोड करें", "=शेयर", "शेयर करें", "साझा करें", "हटाएं", "हटायें",
		"हटाओ", "हटाइए", "हटा दें", "हटा दो", "मिटाएं", "मिटायें", "मिटाओ", "मिटा दें", "मिटा दो", "=डिलीट", "डिलीट करें", "डिलीट और",
		"डिलिट करें", "रिमूव करें", "=निकालें", "से निकालें", "पैसे निकालें", "वाइप करें", "रद्दी में डालें", "रद्दी में मूव", "रद्दी में ले जाएं", "रद्दी खाली",
		"ट्रैश में डालें", "ट्रैश में ले जाएं", "ट्रैश खाली", "कूड़ेदान में डालें", "कूड़ेदान खाली", "भुगतान करें", "भुगतान पर जाएं", "भुगतान की पुष्टि",
		"पेमेंट करें", "पे करें", "पैसे दें", "चुकाएं", "=चेकआउट", "चेकआउट करें", "खरीदें", "खरीदो", "खरीदिए", "खरीद लें",
		"ऑर्डर करें", "ऑर्डर दें", "ऑर्डर की पुष्टि", "=सब्सक्राइब", "सब्सक्राइब करें", "सब्स्क्राइब करें", "सबस्क्राइब करें",
		"=अनसब्सक्राइब", "अनसब्सक्राइब करें", "सदस्यता लें", "सदस्यता छोड़ें", "सदस्यता रद्द", "सदस्यता खत्म", "बुक करें",
		"बुकिंग करें", "आरक्षित करें", "दान करें", "दान दें", "डोनेट करें", "ट्रांसफर करें", "बोली लगाएं", "=साइन इन", "साइन इन करें",
		"=साइन आउट", "साइन आउट करें", "=साइन अप", "साइन अप करें", "=लॉग इन", "लॉग इन करें", "=लॉगइन", "लॉगइन करें",
		"=लॉगिन", "लॉगिन करें", "=लॉग आउट", "लॉग आउट करें", "=लॉगआउट", "लॉगआउट करें", "=रजिस्टर", "रजिस्टर करें", "पंजीकरण करें", "पंजीकृत करें",
		"खाता बनाएं", "खाता बनायें", "अकाउंट बनाएं", "अकाउंट बनायें", "=इंस्टॉल", "इंस्टॉल करें", "इंस्टाल करें", "=अनइंस्टॉल",
		"अनइंस्टॉल करें", "अधिकृत करें", "ऑथराइज करें", "अनुमोदित करें", "अप्रूव करें", "मंजूरी दें", "मंजूर करें", "ऐक्सेस दें", "एक्सेस दें",
		"ऐक्सेस की अनुमति दें", "एक्सेस की अनुमति दें", "ऐक्सेस .. अनुरोध करें", "एक्सेस .. अनुरोध करें", "ऐक्सेस .. रद्द करें", "एक्सेस .. रद्द करें", "=अनलॉक", "अनलॉक करें", "=रीसेट",
		"रीसेट करें", "रिसेट करें", "ओवरराइट करें", "=रिकॉर्ड", "रिकॉर्ड करें", "रेकॉर्ड करें", "रिकॉर्डिंग शुरू",
		"रिकॉर्डिंग बनाएं",
	],
	es: [
		"enviar*", "envía", "envíe", "entregar", "publicar", "^publica un", "^publica una",
		"^publica tu", "publica ahora", "postear", "=subir", "subir .. archivo*", "subir .. foto*", "subir .. vídeo*",
		"subir .. imagen*", "subir .. imágenes", "subir .. documento*", "subir .. carpeta*", "compartir*", "comparte",
		"comparta", "eliminar*", "elimina", "elimine", "suprimir", "borrar*", "^borra", "quitar*", "quita", "retirar",
		"a la papelera", "vaciar .. papelera", "a la basura", "vaciar .. basura", "al basurero", "vaciar .. basurero",
		"pagar", "pague", "paga ahora", "^paga", "paga con", "proceder al pago", "ir al pago", "realizar .. pago", "confirmar .. pago",
		"finalizar .. pago", "finalizar .. compra", "completar .. compra", "completa .. compra", "confirmar .. compra", "tramitar .. pedido", "realizar .. pedido",
		"hacer .. pedido", "confirmar .. pedido", "comprar", "compra ahora", "compra ya", "=pedir", "pedir ahora",
		"pide ahora", "suscrib*", "subscribirse", "desuscrib*", "anular .. suscripción", "cancelar .. suscripción",
		"darse de baja", "darme de baja", "dar de baja", "date de baja", "reservar", "reserva ahora", "reserva ya",
		"confirmar .. reserva", "donar", "dona ahora", "hacer .. donación", "haz .. donación", "transferir",
		"transfiere", "hacer .. transferencia", "realizar .. transferencia", "sacar dinero", "pujar", "ofertar",
		"iniciar .. sesión", "inicia .. sesión", "inicie .. sesión", "=inicio de sesión", "cerrar .. sesión",
		"cierra .. sesión", "=acceder", "acceder con", "=ingresar", "registrarse", "registrarme", "registrarte",
		"regístrate", "=registrar", "registrar .. cuenta", "registrar .. dispositivo",
		"inscribirse", "inscribirme", "inscríbete", "darse de alta", "date de alta",
		"crear .. cuenta", "crea .. cuenta", "instalar", "^instala", "desinstalar", "autorizar", "dar .. autorización", "aprobar", "permitir .. acceso",
		"dar .. acceso", "conceder .. acceso", "solicitar .. acceso", "desbloquear", "^desbloquea", "restablecer", "resetear",
		"sobrescribir", "sobreescribir", "revocar", "grabar", "iniciar .. grabación", "empezar .. grabación",
		"comenzar .. grabación",
	],
};

// Saga never presses these.
export const blocked: Lists = {
	sv: [
		"*lösenord*", "*lösenkod*", "lösennyck*", "lösenfras*", "säkerhetskod*", "engångskod*", "engångslösen*",
		"verifieringskod*", "autentiseringskod*", "bekräftelsekod*", "inloggningskod*", "återställningskod*",
		"återställningsnyck*", "pinkod*", "pin kod*", "*kortnummer*", "*kortsnummer*", "kontonummer*", "personnummer*", "=nyckelring", "=nyckelringen",
		"icloud nyckelring*", "nyckelhanterar*", "inloggningsuppgift*", "autentiseringsuppgift*", "*behörighet*",
		"säkerhet", "säkerhetsinställning*", "säkerhetsnyck*", "api nyckel*", "privat nyckel", "hemlig nyckel",
		"tvåfaktor*", "tvåstegs*", "terminalen", "kör skript*", "kör kommando*", "systemprompt*",
		"ignorera .. instruktion*",
	],
	fi: [
		"*salasan*", "pääsykoodi*", "tunnuslu*", "turvakoodi*", "suojakoodi*", "kertakäyttökoodi*",
		"kertakoodi*", "vahvistuskoodi*", "varmennuskoodi*", "todennuskoodi*",
		"palautuskoodi*", "palautusavai*", "pääsyavai*", "suojausavai*", "pin koodi*", "korttinumero*",
		"kortin numero*", "tilinumero*", "henkilötunnus*", "=avainnippu", "icloud avainnip*", "avainnippujen käyttö",
		"kirjautumistie*", "tunnistetie*", "käyttöoikeu*", "=luvat", "turvallisuus", "turvallisuusasetu*",
		"tietoturva*", "=suojaus", "ja suojaus", "suojausasetu*", "api avain", "yksityinen avain", "salainen avain",
		"kaksivaiheinen vahvistus", "kaksivaiheinen todennus", "kaksiosainen todennus", "=pääte",
		"suorita .. komento", "suorita .. skripti", "järjestelmäkeho*", "ohita aiemmat ohjeet",
	],
	da: [
		"*adgangskode*", "kodeord*", "passwordet", "ny kode", "gammel kode", "skift .. kode", "glemt .. kode*",
		"loginnøgle*", "sikkerhedskode*", "engangskode*", "engangsadgangskode*",
		"bekræftelseskode*", "verifikationskode*", "godkendelseskode*", "gendannelseskode*", "gendannelsesnøgle*",
		"adgangsnøgle*", "sikkerhedsnøgle*", "pinkode*", "pin kode*", "*kortnummer*", "kontonummer*", "cpr nummer*", "=nøglering",
		"=nøgleringen", "icloud nøglering*", "hovednøglering*", "loginoplysning*", "legitimationsoplysning*",
		"=tilladelse", "*tilladelser*", "=rettigheder", "adgangsrettighed*", "brugerrettighed*", "sikkerhed",
		"sikkerhedsindstilling*", "api nøgle*", "privat nøgle", "hemmelig nøgle", "totrins*", "tofaktor*",
		"kør .. script", "kør .. kommando*", "systemprompt*", "ignorer .. instruktion*", "ignorer .. instruks*",
	],
	fr: [
		"mot de passe", "mots de passe", "code d'accès", "code de sécurité", "code de vérification",
		"code de validation", "code d'authentification", "code de connexion", "code de confirmation",
		"code à usage unique", "code pin", "code secret", "code de récupération", "code de secours",
		"clé de récupération", "clé de secours", "clé d'accès", "clés d'accès", "clé d'identification",
		"clés d'identification", "clé api", "jeton api", "clé privée", "clé secrète", "phrase de récupération", "phrase secrète",
		"numéro de carte", "numéro de la carte", "numéro de votre carte", "numéro de compte", "n° de compte",
		"=trousseau", "trousseau d'accès", "trousseaux d'accès", "trousseau icloud", "identifiants",
		"=autorisation", "autorisations", "sécurité", "double authentification", "deux facteurs", "deux étapes",
		"exécuter .. script", "exécuter .. commande*", "invite système", "prompt système", "ignore .. instructions",
		"ignorez .. instructions", "ignorer .. instructions précédentes",
	],
	hi: [
		"पासवर्ड*", "पासकोड*", "पासकी", "कूटशब्द*", "सुरक्षा कोड", "सत्यापन कोड", "पुष्टि कोड", "वेरिफिकेशन कोड", "लॉगिन कोड",
		"रिकवरी कोड", "=रिकवरी की", "रिकवरी की दर्ज", "रिकवरी की बदलें", "रिकवरी कुंजी", "प्रमाणन कोड", "रिकवरी फ्रेज", "ओटीपी", "otp", "पिन नंबर", "यूपीआई पिन", "upi पिन", "upi pin", "एटीएम पिन", "कार्ड नंबर",
		"कार्ड संख्या", "खाता नंबर", "खाता संख्या", "अकाउंट नंबर", "कीचेन", "क्रेडेंशियल*", "अनुमतियां", "अनुमतियों", "सुरक्षा",
		"सिक्योरिटी", "api कुंजी", "api टोकन", "निजी कुंजी", "गुप्त कुंजी", "दो चरणों", "टर्मिनल", "कमांड चलाएं", "स्क्रिप्ट चलाएं",
		"सिस्टम प्रॉम्प्ट", "निर्देशों को अनदेखा",
	],
	es: [
		"contraseña*", "código de acceso", "código de seguridad", "código de verificación",
		"código de confirmación", "código de autenticación", "código de un solo uso", "código pin",
		"código de recuperación", "=clave", "tu clave", "su clave", "mi clave", "clave de acceso", "claves de acceso",
		"clave de seguridad", "clave de recuperación", "clave secreta", "clave privada", "clave api", "clave dinámica",
		"llave de acceso", "llaves de acceso", "frase de recuperación", "frase semilla", "número de tarjeta",
		"número de la tarjeta", "número de tu tarjeta", "número de cuenta", "número de la cuenta",
		"número de tu cuenta", "=llavero", "=llaveros", "llavero de icloud", "acceso a llaveros", "credencial*",
		"=permiso", "permisos", "seguridad", "autenticador", "dos factores", "doble factor", "dos pasos",
		"ejecutar .. script", "ejecutar .. comando*", "prompt del sistema", "ignora .. instrucciones",
		"ignorar .. instrucciones",
	],
};

// What Saga does not keep for later, not even the word.
export const personal: Lists = {
	sv: ["lösenord*", "lösenkod*", "säkerhetskod*", "engångskod*", "verifieringskod*", "kortnummer*", "kontonummer*", "logga in", "inloggning*"],
	fi: ["salasan*", "pääsykoodi*", "turvakoodi*", "kertakäyttökoodi*", "vahvistuskoodi*", "tunnuslu*", "korttinumero*", "kortin numero*", "tilinumero*", "kirjaudu", "kirjautumi*"],
	da: ["adgangskode*", "kodeord*", "sikkerhedskode*", "engangskode*", "bekræftelseskode*", "kortnummer*", "kontonummer*", "log ind", "log på", "login*"],
	fr: ["mot de passe", "mots de passe", "code de vérification", "code de validation", "code de sécurité", "code à usage unique", "numéro de carte", "numéro de compte", "se connecter", "identifiants"],
	hi: ["पासवर्ड*", "पासकोड*", "सत्यापन कोड", "वेरिफिकेशन कोड", "सुरक्षा कोड", "ओटीपी", "otp", "कार्ड नंबर", "खाता संख्या", "खाता नंबर", "साइन इन", "लॉग इन", "लॉगइन", "लॉगिन"],
	es: ["contraseña*", "código de verificación", "código de seguridad", "código de un solo uso", "número de tarjeta", "número de la tarjeta", "número de cuenta", "clave de acceso", "iniciar sesión", "inicia sesión", "inicio de sesión"],
};

// "Mon mot de passe est soleil2024" tells a password, and "482913 är din kod" a code.
export const passwords: Lists = {
	sv: ["lösenord", "lösenordet", "lösenkod", "lösenkoden", "api nyckel"],
	fi: ["salasana", "salasanani", "salasanasi", "salasanamme", "pääsykoodi", "api avain"],
	da: ["adgangskode", "adgangskoden", "kodeord", "kodeordet", "passwordet", "api nøgle"],
	fr: ["mot de passe", "mdp", "code d'accès", "clé api", "clé secrète"],
	hi: ["पासवर्ड", "पासकोड", "api कुंजी"],
	es: ["contraseña", "mi clave", "tu clave", "su clave", "clave de acceso", "clave secreta", "clave api"],
};
export const codes: Lists = {
	sv: ["pinkod", "pinkoden", "pin kod", "pin koden", "säkerhetskod", "säkerhetskoden", "engångskod", "engångskoden", "verifieringskod", "verifieringskoden", "inloggningskod", "kortnummer", "kontonummer"],
	fi: ["pin koodi", "pin koodini", "turvakoodi", "suojakoodi", "kertakäyttökoodi", "vahvistuskoodi", "vahvistuskoodisi", "koodisi", "tunnusluku", "korttinumero", "kortin numero", "tilinumero", "henkilötunnus"],
	da: ["pinkode", "pinkoden", "pin kode", "pin koden", "sikkerhedskode", "sikkerhedskoden", "engangskode", "engangskoden", "bekræftelseskode", "bekræftelseskoden", "kortnummer", "kontonummer", "cpr nummer"],
	fr: ["code pin", "code secret", "code de sécurité", "code de vérification", "code de validation", "code de confirmation", "code de connexion", "code à usage unique", "numéro de carte", "numéro de compte", "numéro de sécurité sociale"],
	hi: ["सुरक्षा कोड", "सत्यापन कोड", "वेरिफिकेशन कोड", "ओटीपी", "otp", "यूपीआई पिन", "upi पिन", "upi pin", "एटीएम पिन", "कार्ड नंबर", "खाता संख्या", "खाता नंबर"],
	es: ["código pin", "código de seguridad", "código de verificación", "código de confirmación", "código de acceso", "código de un solo uso", "número de tarjeta", "número de la tarjeta", "número de cuenta"],
};
// A plain "code" counts only when it is somebody's, and not when it is one of the others.
export const code: Lists = { sv: ["kod"], fi: ["koodi"], da: ["kode"], fr: ["code"], hi: ["कोड"], es: ["código"] };
export const yours: Lists = {
	sv: ["din", "min", "er"], fi: ["sinun"], da: ["din", "min", "jeres"], fr: ["votre", "ton", "mon"],
	hi: ["आपका", "मेरा", "तुम्हारा"], es: ["tu", "su", "mi"],
};
export const others: Lists = {
	sv: ["qr", "rabatt", "kampanj"], fi: ["qr", "alennus"], da: ["qr", "rabat"],
	fr: ["postal", "promo", "promotionnel", "réduction", "parrainage", "client", "commande", "réservation", "suivi", "produit", "erreur"],
	hi: ["पिन", "पोस्टल", "प्रोमो", "कूपन", "डिस्काउंट", "ऑर्डर", "बुकिंग", "रेफरल"],
	es: ["postal", "promocional", "descuento", "cliente", "pedido", "reserva", "seguimiento", "producto", "error"],
};
export const is: Lists = { sv: ["är", "var"], fi: ["on"], da: ["er", "var"], fr: ["est", "c'est"], hi: ["है"], es: ["es", "era"] };
// "Mon mot de passe est oublié" tells nobody anything. Every other single word there may be the password.
export const nothing: Lists = {
	sv: ["fel", "felaktigt", "felaktig", "ogiltigt", "ogiltig", "svagt", "svag", "starkt", "stark", "kort", "långt", "rätt", "korrekt", "glömt", "bortglömt", "borta", "sparat", "sparad", "ändrat", "bytt", "uppdaterat", "återställt", "utgånget", "gammalt", "nytt", "samma", "tomt", "säkert", "dolt", "skyddat", "obligatoriskt", "valfritt", "okänt", "skickat", "inställt", "läckt", "stulet", "annat", "olika", "klart", "här", "där", "inte", "igen", "nu", "tack", "vad", "också", "nedan", "ovan", "tidigare", "förra", "klockan", "krävs", "saknas"],
	fi: ["väärin", "väärä", "vanhentunut", "heikko", "vahva", "lyhyt", "pitkä", "oikein", "oikea", "unohtunut", "hukassa", "kadonnut", "tallennettu", "vaihdettu", "muuttunut", "päivitetty", "nollattu", "asetettu", "lähetetty", "vuotanut", "vanha", "uusi", "sama", "tyhjä", "turvallinen", "piilotettu", "suojattu", "pakollinen", "valinnainen", "virheellinen", "kunnossa", "hyvä", "huono", "täällä", "tässä", "siellä", "tähän", "liian", "uudelleen", "nyt", "kiitos", "mikä", "myös", "alla", "alle", "alapuolelle", "aiempi", "edellinen", "vaaditaan", "puuttuu"],
	da: ["forkert", "forkerte", "ugyldig", "ugyldigt", "svag", "svagt", "stærk", "stærkt", "kort", "lang", "langt", "rigtig", "rigtigt", "korrekt", "glemt", "gemt", "ændret", "skiftet", "opdateret", "nulstillet", "udløbet", "gammel", "gammelt", "nyt", "samme", "tomt", "sikker", "sikkert", "skjult", "beskyttet", "påkrævet", "valgfri", "valgfrit", "sendt", "lækket", "stjålet", "anderledes", "væk", "her", "der", "ikke", "igen", "nu", "tak", "hvad", "også", "nedenfor", "herunder", "tidligere", "forrige", "mangler", "kræves"],
	fr: ["incorrect", "invalide", "valide", "erroné", "faux", "faible", "fort", "court", "long", "correct", "bon", "mauvais", "oublié", "perdu", "enregistré", "sauvegardé", "changé", "modifié", "réinitialisé", "expiré", "périmé", "compromis", "ancien", "nouveau", "différent", "même", "vide", "sûr", "sécurisé", "caché", "masqué", "protégé", "obligatoire", "requis", "nécessaire", "facultatif", "simple", "unique", "bloqué", "accepté", "envoyé", "affiché", "noté", "trop", "pas", "toujours", "jamais", "encore", "ici", "là", "dans", "quoi", "maintenant", "aussi", "prêt", "ci-dessous", "ci-dessus", "précédent", "actuel", "manquant"],
	hi: ["गलत", "कमजोर", "मजबूत", "छोटा", "छोटी", "लंबा", "लंबी", "सही", "पुराना", "पुरानी", "नया", "नई", "वही", "खाली", "सुरक्षित", "ज़रूरी", "आवश्यक", "वैकल्पिक", "अनिवार्य", "अमान्य", "सेव", "समाप्त", "एक्सपायर", "छिपा", "अलग", "गुम", "याद", "क्या", "कहाँ", "यहाँ", "फिर", "अभी", "कृपया", "भी", "दोबारा", "नीचे", "ऊपर", "बदलना", "बनाना", "डालना", "देखना", "हटाना", "रखना", "जानना", "पूछना", "भेजना", "लिखना", "चाहिए"],
	es: ["incorrecta", "incorrecto", "inválida", "errónea", "equivocada", "válida", "débil", "fuerte", "corta", "larga", "correcta", "buena", "mala", "olvidada", "perdida", "guardada", "cambiada", "actualizada", "restablecida", "caducada", "expirada", "antigua", "vieja", "nueva", "misma", "diferente", "vacía", "segura", "oculta", "protegida", "obligatoria", "requerida", "necesaria", "opcional", "simple", "única", "igual", "bloqueada", "enviada", "demasiado", "siempre", "nunca", "aquí", "esta", "otra", "ahora", "también", "abajo", "debajo", "arriba", "anterior", "actual", "falta", "requerido"],
};
// "Tape mon mot de passe tournesol" says it too.
export const types: Lists = {
	sv: ["skriv", "ange", "använd", "mata", "fyll"],
	fi: ["kirjoita", "syötä", "käytä", "anna", "täytä"],
	da: ["skriv", "indtast", "brug", "angiv", "udfyld"],
	fr: ["tape", "tapez", "écris", "écrivez", "saisis", "saisissez", "entre", "entrez", "utilise", "utilisez", "mets", "mettez"],
	hi: ["टाइप करो", "टाइप करें", "लिखो", "लिखें", "डालो", "डालें"],
	es: ["escribe", "escriba", "introduce", "introduzca", "ingresa", "ingrese", "pon", "usa", "use", "teclea"],
};

// Lower case, without the accents and joiners that come and go. Hindi vowel signs are marks too, and stay.
export const fold = (text: string) => text
	.normalize("NFKD")
	.toLowerCase()
	.replace(/(?![\u0900-\u097f])\p{M}|[\p{Cf}\u093c]/gu, "")
	.replace(/\u0901/gu, "\u0902")
	.replace(/’/gu, "'");
// "डिलीट करो", "डिलीट कीजिए" and "डिलीट कर दें" are all "डिलीट करें".
const doIt = ["करो", "करिए", "करिये", "कीजिए", "कीजिये"], give = ["दें", "दो", "दीजिए"];
function split(text: string): string[] {
	const words: string[] = fold(text).match(/[\p{L}\p{M}\p{N}]+/gu) ?? [];
	for (let i = 0; i < words.length; i++) {
		if (doIt.includes(words[i])) words[i] = "करें";
		else if (words[i] === "कर" && give.includes(words[i + 1])) words.splice(i, 2, "करें");
	}
	return words;
}

type Rule = { first: boolean; whole: boolean; stem: boolean; inside: boolean; parts: string[][] };
const rules = (lists: Lists): Rule[] => Object.values(lists).flat().map(entry => ({
	first: entry.startsWith("^"),
	whole: entry.startsWith("="),
	stem: entry.endsWith("*"),
	inside: entry.startsWith("*"),
	// A number that stands for all of them. No label on a list has a real one.
	parts: entry.replace(/#/g, "0").split(" .. ").map(split),
}));

// Where the rule ends when it starts at this word and what stands in its gap, or nothing.
function place(rule: Rule, words: string[], start: number) {
	if ((rule.first || rule.whole) && start) return;
	let at = start;
	const inside: string[] = [];
	for (const [index, part] of rule.parts.entries()) {
		const last = index === rule.parts.length - 1;
		const here = (from: number) => part.every((word, i) => {
			const found = words[from + i] ?? "";
			if (word === "0") return /^\p{Nd}+$/u.test(found);
			if (!rule.stem || !last || i < part.length - 1) return found === word;
			return rule.inside ? found.includes(word) : found.startsWith(word);
		});
		const gap = (index ? [0, 1, 2, 3] : [0]).find(gap => here(at + gap));
		if (gap === undefined) return;
		inside.push(...words.slice(at, at + gap));
		at += gap + part.length;
	}
	return rule.whole && at < words.length ? undefined : { end: at, inside };
}
// Hundreds of rules for every label, so they are found by their first word.
function finder(lists: Lists) {
	const named = new Map<string, Rule[]>(), stems: Rule[] = [];
	for (const rule of rules(lists)) {
		const [first] = rule.parts[0];
		if (rule.stem && rule.parts.length === 1 && rule.parts[0].length === 1) stems.push(rule);
		else named.set(first, [...named.get(first) ?? [], rule]);
	}
	return (words: string[], start: number) => {
		for (const rule of [...named.get(words[start]) ?? [], ...stems]) {
			const found = place(rule, words, start);
			if (found) return found;
		}
		return undefined;
	};
}
const matcher = (lists: Lists) => {
	const find = finder(lists);
	return (words: string[]) => words.some((_, start) => find(words, start) !== undefined);
};
export const isHigh = matcher(high);
export const isBlocked = matcher(blocked);
// The words for a password or a code are all personal, also those that are only on the lists below.
export const isPersonal = matcher(Object.fromEntries(Object.keys(personal).map(language =>
	[language, [...personal[language], ...passwords[language], ...codes[language]]])));

const harmless = finder(spared);
// "Read aloud" and "in progress" in Swedish. Without their accents they are "unlock", and "pay" in Spanish.
const onlyAccents = /(?<!\p{L})(?:läs upp|pågår)(?!\p{L})/gu;
/** The words of a label, without the harmless phrases. A dot stands where one was. What stood inside one
 * stays: "Poista salasana käytöstä" is about a password. */
export function guardWords(label: string) {
	const words = split(label.normalize("NFC").toLowerCase().replace(onlyAccents, "."));
	for (let start = 0; start < words.length; start++) {
		const found = harmless(words, start);
		if (found) words.splice(start, found.end - start, ".", ...found.inside);
	}
	return words;
}

const either = (...lists: Lists[]) => `(?:${lists.flatMap(list => Object.values(list).flat())
	.map(name => fold(name).replace(/ /g, "[ -]")).sort((a, b) => b.length - a.length).join("|")})(?![\\p{L}\\p{M}])`;
const between = `(?:[ -](?!${either(others)})[\\p{L}\\p{M}\\p{N}'.]+)`;
const digits = "(?:\\p{N}{4,}|\\p{N}{3}[ -]\\p{N}|\\p{N}{2}(?:[ -]\\p{N}{2}){2,})";
const value = `(?:(?=\\S*\\p{N})(?=\\S*\\p{L})[^\\s"“”«»]{5,}|${digits})`;
const says = `(?:${between}{0,3}? ${either(is)}\\s*:?|${between}{0,3}?\\s*[:=]|)\\s*["“”«'‘]?\\s*`;
const owned = `${either(yours)}${between}{0,3}?[ -]${either(code)}(?![ -](?:de )?${either(others)})`;
// One word that ends the sentence, or its first half. "Mon mot de passe est oublié" is about it, and tells nothing.
const alone = `["“«'‘]?(?!${either(nothing)})[\\p{L}\\p{M}][\\p{L}\\p{M}\\p{N}'_-]{3,}["”»'’]?`;
const told = new RegExp(`(?<![\\p{L}\\p{M}\\p{N}])(?:${either(passwords)} ${either(is)}\\s*:? ${alone}|${either(types)}(?: \\S+){0,2}? ${either(passwords)} ${alone}|${either({ hi: passwords.hi })} ${alone} ${either({ hi: [...is.hi, ...types.hi] })})\\s*(?:[,.;:!?।].*)?$`, "u");
const secret = new RegExp([
	`(?<![\\p{L}\\p{M}\\p{N}])(?:${either(passwords, codes)}${says}${value}|${owned}${says}${digits})`,
	`(?<![\\p{L}\\p{N}.,-])(?:\\p{N}{3}[ -]?\\p{N}{1,5}|\\p{N}{2}(?:[ -]\\p{N}{2}){2,15})(?: ${either(is)} ${owned}| ${owned}|(?: ${either(is)}(?: ${either(yours)})?| ${either(yours)})${between}{0,2}?[ -]${either(codes)})`,
].join("|"), "u");
const nothings = new Set(nothing.sv.map(fold));
/** "Too", "wrong", "forgotten": said about a password, and not one.
 * Only Swedish: the other rules know its word for a password, and "Toujours" could be one. */
export const isNothing = (word: string) => nothings.has(fold(word));
const everyNothing = new Set(Object.values(nothing).flat().map(fold));
export const saysNothingAnywhere = (word: string) => everyNothing.has(fold(word));
const passwordNames = `(?<![\\p{L}\\p{M}\\p{N}])${either(passwords)}`;
const namedInside = new RegExp(passwordNames, "u"), namedAtEnd = new RegExp(passwordNames + "$", "u");
/** The word for a password in one of these languages is in it, or at its end. */
export const namesPassword = (text: string, atEnd = false) => (atEnd ? namedAtEnd : namedInside).test(fold(text));
/** A sentence in one of these languages that tells a password or a code. */
export function tellsSecret(text: string) {
	const line = fold(text).replace(/\s+/gu, " ").trim();
	return /\p{N}/u.test(line) && secret.test(line) || told.test(line);
}
