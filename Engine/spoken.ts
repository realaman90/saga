import { fold } from "./guard-words.js";

// The answers that mean yes when Saga offered a site, in the languages it is shown in. The same list
// as in Sources/Saga/Spoken.swift. A test compares them. The app knows which language is on the screen,
// and asks anyway when a yes was in another one.
const yes = [
	"ja", "jo", "jep", "ok", "okay", "ja tak", "gør det", "ja gør det", "bare gør det", "åbn", "åbn den",
	"ja åbn den", "fortsæt", "ja fortsæt", "godkend", "bekræft", "selvfølgelig", "kør",
	"sí", "sí sí", "vale", "sí vale", "ok", "claro", "claro que sí", "por supuesto", "hazlo", "sí hazlo",
	"sí por favor", "adelante", "sí adelante", "ábrelo", "ábrela", "sí ábrelo", "sí ábrela", "de acuerdo",
	"continúa", "sí continúa", "confirma", "confirmo",
	"kyllä", "joo", "juu", "jep", "ok", "okei", "selvä", "tee se", "tee niin", "joo tee se", "kyllä tee se",
	"kyllä kiitos", "joo kiitos", "anna mennä", "avaa", "avaa se", "joo avaa se", "kyllä avaa se", "jatka",
	"joo jatka", "kyllä jatka", "hyväksy", "vahvista", "totta kai",
	"oui", "ouais", "oui oui", "ok", "d’accord", "oui d’accord", "vas-y", "oui vas-y", "allez-y", "oui allez-y",
	"fais-le", "oui fais-le", "faites-le", "oui faites-le", "oui s’il te plaît", "oui s’il vous plaît", "ouvre",
	"ouvre-le", "oui ouvre-le", "ouvrez-le", "oui ouvrez-le", "continue", "oui continue", "continuez",
	"confirme", "je confirme", "bien sûr",
	"हाँ", "हां", "हाँ जी", "जी हाँ", "हां जी", "जी हां", "ठीक है", "हाँ ठीक है", "ओके", "कर दो", "कर दीजिए",
	"हाँ कर दो", "हां कर दो", "हाँ कर दीजिए", "हां कर दीजिए", "खोलो", "खोल दो", "खोलिए", "हाँ खोलो", "हां खोलो",
	"हाँ खोल दो", "हां खोल दो", "ok", "haan", "haan ji", "ji haan", "theek hai", "thik hai", "kar do",
	"haan kar do", "khol do", "haan khol do", "kholo",
	"ja", "japp", "jo", "jodå", "jadå", "ok", "okej", "visst", "absolut", "gärna", "ja gärna", "ja tack",
	"gör det", "ja gör det", "kör", "ja kör", "öppna", "öppna den", "ja öppna", "ja öppna den", "fortsätt",
	"ja fortsätt", "godkänn", "bekräfta", "självklart",
];
// Hindi vowel signs stay: without them "yes" and "is" are the same.
const plain = (text: string) => fold(text).match(/[\p{L}\p{M}\p{N}]+/gu)?.join(" ") ?? "";
const known = new Set(yes.map(plain));
export const saysYes = (text: string) => known.has(plain(text));

// "Kom ihåg att …": the same words as Remembering in Sources/Saga/Spoken.swift.
const tongues = [
	{
		start: ["husk"],
		asks: ["hvad", "hvilken", "hvilket", "hvilke", "hvornår", "hvem", "hvorfor", "hvordan", "hvor", "om"],
		unsure: ["ikke", "aldrig", "uden", "undtagen", "hvis", "medmindre", "i stedet"],
		personal: ["privat", "inkognito", "hemmelig", "adresse", "telefon", "mail", "bank", "konto", "kort", "besked"],
	},
	{
		start: ["recuerda", "acuérdate de", "acuérdate", "ten en cuenta"],
		asks: ["cuál", "cuándo", "quién", "por qué", "cómo", "dónde", "si", "lo que"],
		unsure: ["no", "nunca", "jamás", "sin", "salvo", "excepto", "si", "en vez"],
		personal: ["privado", "privada", "incógnito", "secreto", "dirección", "teléfono", "correo", "banco", "cuenta", "tarjeta", "mensaje"],
	},
	{
		start: ["muista", "pidä mielessä"],
		asks: ["mitä", "mikä", "milloin", "kuka", "miksi", "miten", "missä", "mihin"],
		unsure: ["ei", "en", "et", "älä", "ilman", "paitsi", "jos", "sen sijaan"],
		personal: ["yksityinen", "yksityisesti", "salainen", "osoite", "osoitteeni", "puhelin", "puhelinnumeroni", "sähköposti", "sähköpostini", "pankki", "tili", "tilini", "kortti", "korttini", "viesti"],
	},
	{
		start: ["retiens", "retenez", "souviens-toi", "souvenez-vous", "rappelle-toi", "rappelez-vous", "n’oublie pas", "n’oubliez pas"],
		asks: ["ce que", "ce qui", "quoi", "quel", "quelle", "quand", "pourquoi", "comment", "où", "si", "qui"],
		unsure: ["ne", "n", "pas", "jamais", "sans", "sauf", "si", "au lieu"],
		personal: ["privé", "privée", "secret", "adresse", "téléphone", "mail", "e-mail", "banque", "compte", "carte", "message"],
	},
	{
		start: ["याद रखो", "याद रखना", "याद रखिए", "याद रखिएगा", "yaad rakho", "yaad rakhna"],
		asks: ["क्या", "कब", "कौन", "क्यों", "कैसे", "कहाँ", "kya", "kab", "kaun", "kyun", "kaise", "kahan"],
		unsure: ["नहीं", "मत", "कभी", "बिना", "अगर", "सिवाय", "nahi", "nahin", "mat", "bina", "agar"],
		personal: ["निजी", "प्राइवेट", "गुप्त", "पता", "फ़ोन", "फोन", "ईमेल", "बैंक", "खाता", "कार्ड", "मैसेज"],
	},
	{
		start: ["kom ihåg", "lägg på minnet"],
		asks: ["vad", "vilken", "vilket", "vilka", "när", "vem", "varför", "hur", "var", "om"],
		unsure: ["inte", "aldrig", "utan", "förutom", "ifall", "såvida", "istället", "i stället"],
		personal: ["privat", "inkognito", "hemlig", "hemligt", "adress", "telefon", "mejl", "mail", "bank", "konto", "kort", "meddelande"],
	},
].map(({ start, asks, unsure, personal }) => ({
	start: start.map(plain), asks: asks.map(plain), not: [...unsure, ...personal].map(plain),
}));
const politely = /^(?:(?:hey|hej|hei|salut|hola|saga|please|snalla|por favor|s il te plait|s il vous plait|कृपया|प्लीज) )+/u;
/** "-appia", "-appen", "-ohjelmaa": the word for app, tied to the app's name. */
export const appWord = /^-(?:app(?:en|ens|ar|arna)|appi(?:a|n|in|lla|lle|lta|ssa|sta|ksi|t)?|(?:ohjelm|sovellu)\p{L}{1,8}|program(?:met|mets)?)(?![\p{L}\p{M}\p{N}\-+])/iu;
/** Something to remember, said clearly, in one of the other languages. */
export function remembers(text: string) {
	const line = plain(text).replace(politely, "");
	for (const { start, asks, not } of tongues) {
		const first = start.find(words => line.startsWith(words + " "));
		if (!first) continue;
		const rest = ` ${line.slice(first.length + 1)} `;
		return !asks.some(word => rest.startsWith(` ${word} `)) && !not.some(word => rest.includes(` ${word} `));
	}
	return false;
}
