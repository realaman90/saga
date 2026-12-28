// Well-known websites by the names people say, so that opening one needs no model. The first part is
// where it is. Then the names it is known by, also as a listener may write them down. A site that isn't
// here still opens: the model finds it, and Saga remembers it for the next time.
const list = `
youtube.com: youtube, yt, यूट्यूब, यू ट्यूब
google.com: google, गूगल
mail.google.com: gmail, g mail, google mail, जीमेल, जी मेल
docs.google.com: google docs, google doc, गूगल डॉक्स
sheets.google.com: google sheets
slides.google.com: google slides
drive.google.com: google drive, गूगल ड्राइव
calendar.google.com: google calendar, गूगल कैलेंडर
maps.google.com: google maps, गूगल मैप्स, गूगल मैप
photos.google.com: google photos, गूगल फोटोज
translate.google.com: google translate, गूगल ट्रांसलेट
meet.google.com: google meet, गूगल मीट
news.google.com: google news, गूगल न्यूज
gemini.google.com: gemini, google gemini, जेमिनी
facebook.com: facebook, फेसबुक
instagram.com: instagram, insta, इंस्टाग्राम, इंस्टा
x.com: twitter, x dot com, ट्विटर
linkedin.com: linkedin, लिंक्डइन, लिंक्डिन, लिंकडइन
reddit.com: reddit, रेडिट
tiktok.com: tiktok, टिकटॉक
pinterest.com: pinterest, पिंटरेस्ट
web.whatsapp.com: whatsapp, whatsapp web, व्हाट्सएप, व्हाट्सऐप, व्हाट्सप्प, वॉट्सऐप, वॉट्सएप
web.telegram.org: telegram, telegram web, टेलीग्राम
messenger.com: messenger, facebook messenger, मैसेंजर
discord.com: discord, डिस्कॉर्ड
slack.com: slack
bsky.app: bluesky
quora.com: quora
medium.com: medium
substack.com: substack
netflix.com: netflix, नेटफ्लिक्स
open.spotify.com: spotify, स्पॉटिफाई, स्पोटिफाई
twitch.tv: twitch, ट्विच
primevideo.com: prime video, amazon prime, amazon prime video, प्राइम वीडियो
disneyplus.com: disney plus, disney
soundcloud.com: soundcloud
vimeo.com: vimeo
imdb.com: imdb
music.apple.com: apple music
tv.apple.com: apple tv
amazon.com: amazon, अमेज़न, अमेज़ॉन, अमेजन
flipkart.com: flipkart, फ्लिपकार्ट
ebay.com: ebay, e bay
etsy.com: etsy
aliexpress.com: aliexpress
ikea.com: ikea
airbnb.com: airbnb, air b and b, air bnb
booking.com: booking com, booking dot com
tripadvisor.com: tripadvisor
uber.com: uber
wikipedia.org: wikipedia, विकिपीडिया
chatgpt.com: chatgpt, chat gbt, चैटजीपीटी, चैट जीपीटी
claude.ai: claude, claude ai, क्लॉड
perplexity.ai: perplexity
grok.com: grok
copilot.microsoft.com: copilot, microsoft copilot
huggingface.co: hugging face
midjourney.com: midjourney
github.com: github, get hub, गिटहब
gitlab.com: gitlab
stackoverflow.com: stack overflow
news.ycombinator.com: hacker news
producthunt.com: product hunt
vercel.com: vercel
netlify.com: netlify
cloudflare.com: cloudflare
figma.com: figma
canva.com: canva, कैनवा
notion.com: notion, नोशन
trello.com: trello
asana.com: asana
linear.app: linear
miro.com: miro
excalidraw.com: excalidraw, excali draw, excalibur draw, excaliber draw
airtable.com: airtable
dropbox.com: dropbox
outlook.com: outlook
onedrive.com: onedrive
icloud.com: icloud
zoom.us: zoom
bbc.com: bbc, bbc news
cnn.com: cnn
nytimes.com: new york times, the new york times
theguardian.com: the guardian, guardian
svt.se: svt
svtplay.se: svt play
aftonbladet.se: aftonbladet
expressen.se: expressen
dn.se: dagens nyheter
blocket.se: blocket
yle.fi: yle
areena.yle.fi: yle areena, areena
hs.fi: helsingin sanomat, hesari
is.fi: ilta sanomat
iltalehti.fi: iltalehti
tori.fi: tori
dr.dk: dr dk
politiken.dk: politiken
lemonde.fr: le monde
lefigaro.fr: le figaro
leboncoin.fr: le bon coin, leboncoin
elpais.com: el pais
marca.com: marca
ndtv.com: ndtv
chess.com: chess com
lichess.org: lichess, li chess
duolingo.com: duolingo
strava.com: strava
speedtest.net: speed test, speedtest
`;
export const places: [host: string, names: string[]][] = list.trim().split("\n").map(line => {
	const at = line.indexOf(": ");
	return [line.slice(0, at), line.slice(at + 2).split(", ")];
});

/** The folders everybody has. The app knows where they are on this computer. */
export const folders: [name: string, names: string[]][] = [
	["downloads", ["downloads", "download", "hämtade filer", "nedladdningar", "nerladdningar", "hämtningar", "lataukset", "latauksiin", "lataukseni",
		"latauskansio", "overførsler", "hentede filer", "téléchargements", "descargas", "डाउनलोड", "डाउनलोड्स"]],
	["documents", ["documents", "dokument", "dokumenten", "asiakirjat", "dokumentit", "tiedostot", "dokumenter", "documentos", "डॉक्यूमेंट", "डॉक्यूमेंट्स"]],
	["desktop", ["desktop", "skrivbord", "skrivbordet", "työpöytä", "työpöydän", "työpöydälle", "skrivebord", "skrivebordet", "bureau", "escritorio", "डेस्कटॉप"]],
	["pictures", ["pictures", "bilder", "kuvat", "billeder", "images", "imágenes", "तस्वीरें", "पिक्चर्स"]],
];

/** Apps of the computer that have another name in the person's language. Only one that is there counts. */
export const translated: [app: string, names: string[]][] = [
	["Notes", ["anteckningar", "muistiinpanot", "noter", "notas", "नोट्स", "नोट"]],
	["Calendar", ["kalender", "kalendern", "kalenteri", "kalenterin", "kalenderen", "calendrier", "calendario", "कैलेंडर"]],
	["Mail", ["mejl", "mejlen", "sähköposti", "sähköpostin", "mailen", "mails", "correo", "मेल"]],
	["Photos", ["foton", "bilder", "kuvat", "billeder", "fotos", "फोटो", "फोटोज", "तस्वीरें"]],
	["Music", ["musik", "musiikki", "musique", "música", "म्यूजिक"]],
	["Reminders", ["påminnelser", "muistutukset", "påmindelser", "rappels", "recordatorios", "रिमाइंडर", "रिमाइंडर्स"]],
	["Messages", ["meddelanden", "viestit", "beskeder", "mensajes", "मैसेज", "मैसेजेस"]],
	["Weather", ["väder", "vädret", "sää", "vejr", "vejret", "météo", "tiempo", "clima", "मौसम"]],
	["Calculator", ["kalkylator", "miniräknare", "miniräknaren", "laskin", "laskimen", "lommeregner", "lommeregneren", "calculatrice", "calculadora", "कैलकुलेटर"]],
	["Maps", ["kartor", "kartta", "kartat", "kort", "plans", "mapas", "मैप्स"]],
	["Clock", ["klocka", "klockan", "kello", "ur", "horloge", "reloj", "घड़ी"]],
];
