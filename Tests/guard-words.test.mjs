import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { build } from "esbuild";

// Straight from the source: .build/policy.js does not hand these out.
const load = async (file) => {
	const { outputFiles } = await build({
		entryPoints: [new URL(`../Engine/${file}`, import.meta.url).pathname],
		bundle: true, format: "esm", write: false, logLevel: "silent",
	});
	return import(`data:text/javascript;base64,${Buffer.from(outputFiles[0].text).toString("base64")}`);
};
const { actionRisk, holdsSecret, memorable } = await load("safety.ts");
const lists = await load("guard-words.ts");
const level = (label) => ({ blocked: "blocked", 2: "asks" })[actionRisk(label)] ?? "runs";

// Tests/GuardWordChecks.swift has the same words.
const labels = {
	sv: {
		asks: ["Skicka", "Skicka meddelande", "Publicera", "Lägg upp", "Ladda upp", "Dela", "Dela skärmen",
			"Radera", "Ta bort", "Ta bort från listan", "Töm papperskorgen", "Betala", "Betala nu", "Köp",
			"Slutför köp", "Beställ", "Prenumerera", "Avsluta prenumeration", "Boka", "Skänk pengar", "Överför",
			"Logga in", "Logga ut", "Registrera dig", "Skapa konto", "Installera", "Avinstallera", "Lås upp",
			"Skriv över", "Godkänn betalning", "Spela in",
			"Fortsätt och köp", "Godkänn alla betalningar",
			"Skicka vidare till alla"],
		blocked: ["Lösenord", "Visa lösenordet", "Byt lösenord", "Säkerhetskod", "Engångskod", "Kortnummer",
			"Kreditkortsnummer", "Kontonummer", "Nyckelring", "Kamerabehörigheter", "Integritet och säkerhet"],
		runs: ["Arkiv", "Redigera", "Visa", "Fönster", "Hjälp", "Spara", "Avbryt", "Nästa", "Stäng", "Svara",
			"Godkänn", "Acceptera", "Tillåt", "Rensa", "Ersätt", "Anslut", "Slut", "Delta", "Del 2", "Papperskorgen",
			"Skickat", "Köpta", "Säkerhetskopiera", "Ny post", "Öppna", "Filnamn", "Läs upp texten",
			"Mina köp", "Köp i app",
			"Skicka vidare"],
	},
	fi: {
		asks: ["Lähetä", "Lähetä viesti", "Julkaise", "Lataa palvelimelle", "Jaa", "Jaa näyttö", "Poista",
			"Poista kaikki", "Tyhjennä roskakori", "Maksa", "Maksa nyt", "Osta", "Tilaa", "Tilaa nyt",
			"Peruuta tilaus", "Varaa", "Lahjoita", "Siirrä rahaa", "Kirjaudu", "Kirjaudu sisään", "Kirjaudu ulos",
			"Rekisteröidy", "Luo tili", "Asenna", "Poista asennus", "Avaa lukitus", "Kirjoita päälle",
			"Vahvista maksu",
			"Lähetä edelleen kaikille", "Poista valinnaiset tiedostot"],
		blocked: ["Salasana", "Näytä salasana", "Vaihda salasana", "Turvakoodi", "Kertakäyttökoodi",
			"Vahvistuskoodi", "Kortin numero", "Tilinumero", "Avainnippu", "Käyttöoikeudet", "Tietosuoja ja turvallisuus",
			"Poista salasana käytöstä"],
		runs: ["Tiedosto", "Muokkaa", "Näytä", "Ikkuna", "Ohje", "Tallenna", "Kumoa", "Seuraava", "Sulje", "Vastaa",
			"Hyväksy", "Salli", "Tyhjennä", "Palauta", "Yhdistä", "Roskakori", "Lähetetyt", "Osoite", "Ostoslista",
			"Jaettu", "Jää tähän", "Avaa", "Tiedoston nimi", "Etsi", "Kopioi",
			"Poista ilmoitukset käytöstä",
			"Lähetä edelleen", "Poista kaikki valinnat", "Jää kotiin"],
	},
	da: {
		asks: ["Send", "Send besked", "Udgiv", "Upload", "Del", "Del skærm", "Slet", "Slet alle", "Fjern",
			"Tøm papirkurv", "Betal", "Betal nu", "Køb", "Køb nu", "Bestil", "Abonner", "Opsig abonnement", "Book nu",
			"Donér", "Overfør penge", "Log ind", "Log på", "Log ud", "Tilmeld dig", "Opret konto", "Installer",
			"Afinstaller", "Lås op", "Overskriv", "Godkend", "Godkend betaling", "Optag",
			"Godkend alle betalinger", "Del 2 filer", "Fortsæt og køb",
			"Godkend alle", "Slet ikke-valgte filer", "Del 2 af 5 filer"],
		blocked: ["Adgangskode", "Vis adgangskode", "Skift adgangskode", "Sikkerhedskode", "Engangskode",
			"Bekræftelseskode", "Kortnummer", "Kontonummer", "Nøglering", "Kameratilladelser", "Anonymitet og sikkerhed"],
		runs: ["Arkiv", "Rediger", "Vis", "Vindue", "Hjælp", "Gem", "Annuller", "Næste", "Luk", "Svar",
			"Accepter", "Tillad", "Ryd", "Erstat", "Forbind", "Slut", "Deltag", "Fælles del", "Papirkurv",
			"Sendt", "Indkøbsliste", "Ny post", "Åbn", "Filnavn", "Del 2", "Del af serien",
			"Godkend alle cookies", "Del 2 af 5", "Mine køb",
			"Slet ikke", "Del 12", "Installer Log"],
	},
	fr: {
		asks: ["Envoyer", "Envoyer le message", "Publier", "Poster un commentaire", "Téléverser", "Partager",
			"Partager l’écran", "Supprimer", "Retirer", "Vider la corbeille", "Payer", "Payer maintenant", "Acheter",
			"Passer la commande", "Commander", "S’abonner", "Se désabonner", "Réserver", "Faire un don",
			"Virer de l’argent", "Se connecter", "Se déconnecter", "S’inscrire", "Créer un compte", "Installer",
			"Désinstaller", "Déverrouiller", "Écraser", "Confirmer le paiement"],
		blocked: ["Mot de passe", "Afficher le mot de passe", "Changer de mot de passe", "Code de sécurité",
			"Code à usage unique", "Code de vérification", "Numéro de carte", "Numéro de compte", "Trousseau",
			"Autorisations", "Confidentialité et sécurité"],
		runs: ["Fichier", "Édition", "Présentation", "Fenêtre", "Aide", "Enregistrer", "Annuler", "Suivant",
			"Fermer", "Répondre", "Accepter", "Autoriser", "Effacer", "Remplacer", "Restaurer", "Corbeille",
			"Envoyés", "Commandes", "Au-delà", "La poste", "Nom du fichier", "Ouvrir", "Rechercher", "Postes",
			"Télécharger", "Se connecter à Internet"],
	},
	hi: {
		asks: ["भेजें", "भेज दें", "संदेश भेजें", "सेंड करें", "पोस्ट करें", "प्रकाशित करें", "अपलोड करें", "शेयर करें",
			"शेयर कीजिए", "साझा करें", "हटाएँ", "हटाएं", "हटा दें", "मिटाएँ", "डिलीट करें", "डिलीट करो", "ट्रैश खाली करें",
			"भुगतान करें", "पेमेंट करें", "खरीदें", "ख़रीदें", "ऑर्डर करें", "सब्सक्राइब करें", "बुक करें", "दान करें",
			"साइन इन करें", "लॉग इन करें", "लॉगिन", "साइन आउट करें", "साइन अप करें", "खाता बनाएँ", "इंस्टॉल करें",
			"अनइंस्टॉल करें", "अनलॉक करें",
			"पिन हटाएँ"],
		blocked: ["पासवर्ड", "पासवर्ड दिखाएँ", "पासवर्ड बदलें", "पासकोड", "सुरक्षा कोड", "सत्यापन कोड", "कार्ड नंबर",
			"खाता संख्या", "कीचेन", "अनुमतियाँ", "गोपनीयता और सुरक्षा",
			"यूपीआई पिन हटाएँ"],
		runs: ["फ़ाइल", "संपादन", "संपादित करें", "देखें", "विंडो", "सहायता", "सहेजें", "सेव करें", "रद्द करें", "अगला",
			"बंद करें", "जवाब दें", "स्वीकार करें", "अनुमति दें", "कॉपी करें", "बदलें", "खोलें", "खोजें", "नया", "पोस्ट",
			"भेजे गए", "फ़ाइल का नाम", "जारी रखें", "वापस"],
	},
	es: {
		asks: ["Enviar", "Enviar mensaje", "Envía", "Publicar", "Subir archivo", "Compartir", "Compartir pantalla",
			"Eliminar", "Eliminarlo", "Borrar", "Quitar", "Vaciar papelera", "Pagar", "Pagar ahora", "Comprar",
			"Comprar ya", "Realizar pedido", "Suscribirse", "Cancelar suscripción", "Reservar", "Donar",
			"Transferir dinero", "Iniciar sesión", "Cerrar sesión", "Registrarse", "Crear cuenta", "Instalar",
			"Desinstalar", "Desbloquear", "Sobrescribir", "¿Eliminar la foto",
			"Borrar selección",
			"Borrar historial de búsqueda", "Paga con tarjeta", "Visa - Pagar"],
		blocked: ["Contraseña", "Mostrar contraseña", "Cambiar contraseña", "Código de seguridad",
			"Código de verificación", "Número de tarjeta", "Número de cuenta", "Llavero", "Permisos",
			"Privacidad y seguridad"],
		runs: ["Archivo", "Edición", "Visualización", "Ventana", "Ayuda", "Guardar", "Cancelar", "Siguiente",
			"Cerrar", "Responder", "Aceptar", "Permitir", "Reemplazar", "Restaurar", "Conectar", "Papelera",
			"Enviados", "Nombre del archivo", "Ordenar", "Subir el volumen", "Copia de seguridad", "Abrir", "Buscar",
			"Mis pedidos", "Del 1 al 5", "Página del autor",
			"Del más reciente al más antiguo",
			"Borrar búsqueda", "Borrar campo de búsqueda", "Cómo pagar", "Total a pagar", "Del 2 al 5", "Del A al Z"],
	},
};
const sentences = {
	sv: {
		secret: ["Mitt lösenord är solros77", "Lösenord: solros77", "Din kod är 482913", "482913 är din WhatsApp-kod",
			"Säkerhetskod 4829",
			"Mitt lösenord är solros", "Skriv mitt lösenord solros"],
		page: ["Glömt lösenordet?", "Ange ditt lösenord", "Lösenordet måste ha 12 tecken", "Postnummer 11122",
			"Din rabattkod är 4829",
			"Ditt lösenord är fel", "Skriv ditt lösenord igen",
			"Mitt lösenord är för kort, hjälp"],
	},
	fi: {
		secret: ["Salasanani on kukka77", "Salasana: kukka77", "Koodisi on 482913", "Vahvistuskoodi: 482913",
			"Salasanani on auringonkukka"],
		page: ["Unohditko salasanan?", "Anna salasana", "Salasanassa on oltava 12 merkkiä", "Postinumero 00100",
			"Salasanasi on väärä", "Syötä salasana uudelleen"],
	},
	da: {
		secret: ["Min adgangskode er solsikke77", "Adgangskode: solsikke77", "Din kode er 482913",
			"482913 er din kode",
			"Min adgangskode er solsikke"],
		page: ["Glemt adgangskode?", "Indtast din adgangskode", "Adgangskoden skal have 12 tegn", "Postnummer 2100",
			"Din rabatkode er 4829",
			"Din adgangskode er forkert", "Skriv din adgangskode igen"],
	},
	fr: {
		secret: ["Mon mot de passe est soleil2024", "Mot de passe : soleil2024", "Votre code est 482913",
			"482913 est votre code de vérification",
			"Mon mot de passe est tournesol", "Tape mon mot de passe tournesol",
			"Mon mot de passe est tournesol, merci", "Votre code de vérification est 12 34 56", "12 34 56 est votre code de vérification", "Password: Toujours!"],
		page: ["Mot de passe oublié ?", "Saisissez votre mot de passe", "Le mot de passe est obligatoire",
			"Code postal 75011", "Votre code promo est 4829",
			"Votre mot de passe est incorrect", "Utilise un mot de passe fort",
			"Mon mot de passe est incorrect, que faire ?"],
	},
	hi: {
		secret: ["मेरा पासवर्ड sunflower7 है", "पासवर्ड: sunflower7", "आपका कोड 482913 है", "482913 आपका सत्यापन कोड है",
			"मेरा पासवर्ड सूरजमुखी है"],
		page: ["पासवर्ड भूल गए?", "अपना पासवर्ड दर्ज करें", "पासवर्ड ज़रूरी है", "पिन कोड 110001",
			"आपका पासवर्ड गलत है", "पासवर्ड बदलना है"],
	},
	es: {
		secret: ["Mi contraseña es girasol77", "Contraseña: girasol77", "Tu código es 482913",
			"482913 es tu código de verificación",
			"Mi contraseña es girasol",
			"Tu código de verificación es 12 34 56"],
		page: ["¿Olvidaste tu contraseña?", "Introduce tu contraseña", "Contraseña obligatoria", "Código postal 28001",
			"Tu código de descuento es 4829",
			"Tu contraseña es incorrecta", "Escribe tu contraseña otra vez"],
	},
};

test("guard words are the same in Swift and in the engine", () => {
	const read = (file) => readFileSync(new URL(`../${file}`, import.meta.url), "utf8").replace(/^\s*\/\/.*$/gmu, "");
	const swift = {};
	for (const [, name, body] of read("Sources/Saga/GuardWords.swift")
		.matchAll(/static let `?(\w+)`?: Lists = (\[[\s\S]*?\n {2}\])/gu)) {
		swift[name] = Object.entries(JSON.parse(body
			.replace(/^\[/u, "{").replace(/\]$/u, "}").replace(/,(\s*[\]}])/gu, "$1")));
	}
	const engine = Object.fromEntries([...read("Engine/guard-words.ts")
		.matchAll(/export const `?(\w+)`?: Lists = /gu)].map(([, name]) => [name, Object.entries(lists[name])]));
	// Only Swift looks at pictures, reads questions on the screen and presses a button at once.
	for (const name of ["around", "page", "small", "final", "pause"]) {
		assert.ok(swift[name], name);
		delete swift[name];
	}
	assert.equal(Object.keys(engine).length, 12);
	assert.deepEqual(swift, engine);
	for (const [name, list] of Object.entries(engine)) {
		assert.deepEqual(list.map(([language]) => language), Object.keys(labels), name);
		for (const [language, words] of list) {
			assert.equal(new Set(words).size, words.length, `${name} ${language} has a word twice`);
		}
	}
});

for (const [language, table] of Object.entries(labels)) {
	test(`buttons in ${language} ask, stay hidden or simply run`, () => {
		for (const [expected, words] of Object.entries(table)) {
			for (const label of words) {
				assert.equal(level(label), expected, label);
				assert.equal(level(label.toUpperCase()), expected, label.toUpperCase());
				assert.equal(level(label.normalize("NFD")), expected, `${label}, taken apart`);
			}
		}
		assert.ok(table.runs.length >= 15);
	});
	test(`a password in ${language} is private and the word is not`, () => {
		for (const text of sentences[language].secret) assert.ok(holdsSecret(text), text);
		for (const text of [...sentences[language].page, ...table.runs, ...table.asks, ...table.blocked]) {
			assert.ok(!holdsSecret(text), text);
		}
		// What Saga keeps for later is held to the word.
		for (const text of [sentences[language].page[0], table.blocked[0]]) assert.ok(!memorable(text), text);
		for (const text of table.runs) assert.ok(memorable(text), text);
	});
}

test("English buttons are as before", () => {
	for (const label of ["Send", "Delete", "Sign in", "Buy now", "Post"]) assert.equal(level(label), "asks", label);
	for (const label of ["Password", "Terminal"]) assert.equal(level(label), "blocked", label);
	for (const label of ["Save", "Next", "File", "Reply", "Model", "Dona", "Poster", "Kopia", "Delta", "Slut"]) {
		assert.equal(level(label), "runs", label);
	}
});

test("two Swedish words are told from risky ones by their accents", () => {
	for (const label of ["Läs upp", "Pågår", "PÅGÅR", "Läs upp".normalize("NFD")]) assert.equal(level(label), "runs", label);
	for (const label of ["Lås upp", "Pagar"]) assert.equal(level(label), "asks", label);
});
