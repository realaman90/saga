import { fold, guardWords, isBlocked, isHigh, isNothing, isPersonal, namesPassword, saysNothingAnywhere, tellsSecret } from "./guard-words.js";

export class Halt extends Error {
	constructor(readonly status: string, readonly detail?: string) {
		super(detail ? `${status}: ${detail}` : status);
	}
}

// What is private is the value, never the word. A page with a Log In button or "Forgot password?"
// says nothing secret, and Saga has to be able to see it and talk about it. A real key, card number
// or password does, and none of those may reach a model, a log or the screen.
const keys =
	/(?<![\p{L}\p{N}])(?:(?:sk[-_]|gh[pousr]_|github_pat_|xox[abprs]-|eyj)[\w.-]{10,}|akia[0-9a-z]{12,}|aiza[\w-]{20,}|bearer [\w.-]{10,}|(?:file|javascript|data):(?=\S))|(?<![\w-])(?=[a-z_]*\d)(?=[\d_]*[a-z])\w{32,}|-----begin [a-z ]*private key/iu;
const secretName =
	"(?:pass(?:word|code|[ -]?phrase)s?|pin(?: code| number)?|security code|cvv|cvc|(?:one.time|verification|authentication|2fa|login|recovery|backup) (?:pass)?(?:code|key|phrase)|seed phrase|access token|api[ _-]?key|(?:client |private |secret )(?:key|secret|token)|l[oö]senord(?:et)?|card number|account number)";
// "Your password is wrong" tells nobody the password.
const saysNothing =
	/^(?:wrong|incorrect|invalid|required|needed|necessary|mandatory|optional|too|not|no|missing|expired|weak|strong|reset|saved|stored|correct|right|hidden|empty|blank|safe|secure|protected|the|an?|in|on|at|for|from|with|by|of|to|never|always|used|case|different|same|gone|forgotten|being|been|set|changed|updated|sent|shown|displayed|here|there|below|above|under|next|asked|entered|accepted|what|where|when|why|how|if|and|or|but|fel|inte|sparat|f[oö]r|p[aå]|s[aå]|en|ett|[•●∙·*.…_-]+)$/iu;
// Also without the space behind it, as text read from a picture may be. "Password issue" says nothing.
const says = "(?:is(?!su(?:e|ing)|n['’]?t|ola|land)|are(?!as?(?!\\p{L})|n['’]?t)|was(?!n['’]?t|h|te)|är(?!ende|li))";
const told = new RegExp(`(?<![\\p{L}\\p{N}])${secretName}\\s*(?:${says}(?:\\s*:)?|[:=])\\s*["“”'‘’]?([^\\s"“”'‘’,;!?]+)`, "giu");
const numbered = new RegExp(`(?<![\\p{L}\\p{N}])${secretName}[ #:]*\\d(?:[ -]?\\d){2,}|pass(?:word|code)[^\\s\\p{L}]*\\d|pass(?:word|code) (?=\\S*\\d)(?=\\S*[a-z])\\S{5,}`, "iu");

// "482913 is your login code", "your code is 482913" and "type my password sunflower" say it another
// way round. A zip code or a promo code opens nothing.
const otherCode = "(?!(?:zip|postal|post|area|promo\\p{L}*|discount|coupon|voucher|country|dress|source|error|status|product|referral|colou?r|bar|qr|order|booking|tracking|reservation)(?!\\p{L}))";
// "My code is 1000 lines long." What an SMS says behind its code is not that: "482913 Tokens expire soon".
const measure = "(?:[.,]\\d+)?\\s*(?:%|(?:times|percent|lines?|rows?|words?|characters?|chars?|bytes?|kb|mb|files?|functions?|tokens?)(?= (?:long|of|in|and|or|but|now|too|so|at|for|with|per|after|before|because|that|which|already|right|larger|smaller|bigger|shorter|longer)(?!\\p{L})|\\s*(?:[.,;:!?)]|$))|(?:x|ms|seconds?|minutes?) (?:slower|faster|quicker|long|longer|late|behind|ahead)(?!\\p{L}))";
// Hindi has digits of its own.
const anyDigits = (rule: string) => rule.replaceAll("\\d", "\\p{Nd}");
const sentCode = new RegExp(anyDigits(`(?<![\\p{L}\\p{N}.,-])(?:\\d{4}[ -]\\d{4}|\\d{3}[ -]?\\d{1,5}|\\d{2}(?:[ -]\\d{2}){2,15}) (?:is|är) (?:(?:your|din) (?:${otherCode}\\S+ ){0,3}(?:pass)?(?:code|kod|pin)|(?:my|the|your) ${secretName})(?!\\p{L})|(?<!\\p{L})(?:your|my) (?:${otherCode}\\S+ ){0,3}code\\s*(?:is|:)\\s*\\d{3}[ -]?\\d{1,5}(?!\\p{N}|x(?!\\p{L})|${measure})`), "iu");
// "Your OTP is 482913", "482913 is your OTP", and a button that says "Copy code 482 913".
const once = "(?:otp|one.time (?:pass)?(?:code|word))(?: (?:code|number|pin))?";
// Not the beginning of a date or a phone number.
const sixDigits = "(?:\\d{4}[ -]\\d{4}|\\d{3}[ -]?\\d{1,5})(?![\\p{L}\\p{N}]|[-.:/]\\d)";
// A phone number and a date have spaces in them, too: "Copy code 415 555 0123".
const copied = `(?:\\d{5,8}(?![\\p{L}\\p{N}]|[-.:/]\\d)|${sixDigits}(?! \\d{2,4}(?![:\\d])))(?!${measure})`;
const onceCode = new RegExp(anyDigits(`(?<![\\p{L}\\p{N}])(?:${once}(?:(?: (?:for|to|from|at|on)(?: [^\\s\\d:]+){1,4}?)?\\s*(?:is|är|[:=])|)[\\s:=#]*${sixDigits}|copy (?:(?:the|this|your) )?(?:(?:login|sms|security) )?code[\\s:=#]*${copied})|(?<![\\p{L}\\p{N}.,-])${sixDigits} (?:is|är) (?:(?:your|my|the|din) )?(?:\\S+ ){0,2}${once}(?![\\p{L}\\p{N}])`), "iu");
const spoken = /(?<!\p{L})(?:type|enter|use|write|put|paste|fill|input|try|add)(?: in)? (?:(?:my|the|this|his|her|our|their) )?(?:\S+ )?(?:password|passcode|pass[ -]?phrase|pin|l[oö]senord(?:et)?) ["“'‘]?([^\s"“”'‘’,;.!?]+)/giu;
const notSpoken = /^(?:fields?|box(?:es)?|managers?|page|screen|section|prompt|input|please|again|now|then|into|instead|hint|rules?|policy|generator|settings|code|number|tab|button|link|option|autofill|help|you|i|we|it|that|this|which|saved|as|one|once|after|before|because|using|via|while|until|since|first|last|twice|automatically|manually|correctly|protection|reset|over|out|up|so)$/iu;

// Words that make a line a sentence. "Correct horse battery staple" has none of them, and "wrong, please
// try again" does. English and Swedish, without their accents.
const inSentence = new Set((
	"the an and or but for are is was were been being not no from its our your my his her their how has have had " +
	"to of in on by at be do does did if we you as with than then that this these those when while after before " +
	"until since because though although however unless unlike instead according consider please try tries again " +
	"enough yet only every each any all must should can cannot will would could may might so too very really " +
	"quite here there now later first also just still already always never sometimes often maybe anymore longer " +
	"shorter least more less most both another other same different somewhere somehow anywhere everywhere inside " +
	"outside below above under next back despite behind during within without around between against about into " +
	"onto over out off up down through near beyond except either neither nor which who what where why whether " +
	"even ever once twice due character characters letter letters number numbers digit digits symbol symbols " +
	"uppercase lowercase minutes account page field screen user username email browser keychain manager attempt " +
	"attempts remaining left administrator support contact working works keeps getting going entered saved stored " +
	"sent shown shows expired reset required needed rejected accepted changed updated blocked locked written " +
	"typed marked used using use show hide forgot remember autofill copy edit change save cancel click press tap " +
	"enter type choose open sign log login continue submit och for din ditt min mitt sin inte ar minst med till " +
	"som eller ett en det den de pa av att kan maste ska skall vill om nar dar har nu igen forsok senare sen " +
	"sedan innan efter redan aldrig alltid fran hos vid utan bara aven ocksa men sa valdigt lite mer mycket " +
	"tecken siffror bokstaver konto kontot sidan faltet sparat sparad andrat bytt skickat glomt fungerar funkar " +
	"behover behovs kravs samma annat"
).split(" "));
// "Easier to remember", "Passphrase: enter your passphrase". In quotes, "easier" is the password.
const compares = /^(?:(?:safer|stronger|better|longer|shorter|easier|easy|harder|hard) (?:than|to|for|if|when|and|with|now)|(?:enter|type|choose|create|repeat|confirm) (?:your|the|an?|it|new|old|current|my|this|again|pin|code|pass\p{L}*))(?!\p{L})/iu;
/** Four or more such words in a row can be a password, also when the first one says something about it. */
function passphrase(rest: string) {
	const words = /^[^.,;:!?"“”'‘’()\n]*/u.exec(rest)![0].trim().split(/\s+/u).slice(0, 4).map(fold);
	return words.length === 4 && words.every(word => /^\p{L}{3,}$/u.test(word) && !inSentence.has(word));
}

// "password": "sunflower7", as a settings text writes it. Also 'db_password' => '…' and "apiKey": "…".
// The value is only looked at, not used up: a whole settings text can be in there, {"data": "{\"password\": …}"}.
const setting = /["'“”‘’`]([\p{L}\p{N}_][\p{L}\p{M}\p{N}_ .:-]{0,60}?)\\{0,3}["'“”‘’`]\s{0,40}(?:\]\s{0,40})?(?::|=>|=)\s{0,40}(?=\\{1,3}["“”]([^"“”\n]{1,200})|\\{1,3}['‘’`]([^'‘’`\n]{1,200})|["“”]((?:\\.|[^"“”\\\n]){1,200})|['‘’`]((?:\\.|[^'‘’`\\\n]){1,200})|(\p{Nd}{3,12})(?![\p{L}\p{N}_.]))/gu;
// "clientSecret", "client_secret" and "CLIENT-SECRET" are "client secret".
const spaced = (name: string) => fold(name.replace(/([\p{Ll}\p{N}])(?=\p{Lu})/gu, "$1 ").replace(/[_.:-]+/gu, " ")).trim();
const passwordName = /(?:pass ?(?:words?|codes?|wd|phrase)|pwd|passwort|kennwort|losenord(?:et)?|(?:recovery|backup|seed) ?(?:phrase|code|key)|mnemonic)$/u;
const keyName = /(?:^| )(?:api|access|secret|private|client|auth|refresh|bearer|signing|encryption|session|webhook|bot|license|consumer|master|app) ?(?:key|secret|token)$|^(?:secret|token|pass)$|(?:apikey|accesstoken|authtoken|clientsecret|secretkey|accesskey|privatekey|refreshtoken)$/u;
const numberName = /(?:^| )(?:pin(?: ?(?:code|number|no))?|otp|cvv2?|cvc2?|security ?code|(?:card|account|konto|kort) ?(?:number|no|nummer)|(?:verification|auth|authentication|login|sms|one ?time|2fa|totp) ?code)$/u;
// "forgotPassword" and "showPassword" name a button.
const aboutIt = /^(?:forgot|forgotten|reset|show|hide|toggle|change|update|needs?|has|have|is|uses?|requires?|no|with|without|invalid|wrong|incorrect|missing|empty|weak|enter|label|error|min|max|allow|enable|disable|remember|save|send|on|view)(?: |$)/u;
// "${DB_PASSWORD}", "<your password>", "••••" and "string" stand where the password would be.
const standIn = /^(?:\$?\{.*\}|<[^<>]*>|\[.*\]|%[^%]*%|%(?:\d+\$)?[sd@]|\$[A-Z_]+|\$\(.*\)|(?:process\.env|env|os\.environ|secrets|vault|op|ssm)[.:[(/].*|[•●∙·*.…xX_#?-]+)$|^[•●∙·*]{3,}(?=\s)/u;
const kindOfValue = /^(?:string|text|str|varchar|char|null|none|nil|true|false|undefined|redacted|masked|removed|filtered|value|n\/a|todo|tbd|unknown|default|plain|bcrypt|scrypt|argon2(?:id)?|sha-?\d+|md5|hash(?:ed)?|encrypted|input|type|number|boolean|object|any)(?:\(\d+\)|\[\]|\?)?(?:\s*[|(].*|(?:\s+(?:not null|null|unique|required|optional|primary key|collate \w+|default(?: (?:null|''|""))?))+[\s,;]*)?$/iu;
const example = /^(?:your|example|sample|dummy|insert|replace|change)(?![\p{L}\p{N}])|placeholder|^\P{Nd}*x{4,}\P{Nd}*$/iu;
const passwordWord = /(?<![\p{L}\p{N}])(?:pass ?(?:words?|codes?|wd|phrase)|losenord(?:et)?)(?![\p{L}\p{N}])/u;
// What it is called in the languages Saga doesn't speak. Translations have those, too.
const passwordAbroad = new RegExp(["passwort", "kennwort", "wachtwoord", "senha", "parola", "hasło", "heslo", "jelszó", "lozinka", "şifre",
	"пароль", "κωδικός", "mật khẩu", "kata sandi", "كلمة المرور", "סיסמה", "密码", "密碼", "パスワード", "비밀번호", "รหัสผ่าน"].map(fold).join("|"), "u");
// Nobody has a password in these letters. A translation has no spaces there.
const withoutSpaces = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}\p{Script=Thai}]/gu;
// A sentence, also in a language Saga doesn't speak: one capital at the start, or letters that have none.
const oneSentence = /^[^\p{Ll}\p{Lu}]*(?:\p{Lu}[^\p{Lu}]*)?$/u;
function tellsSetting([, called, double, single, quoted, one, bare]: RegExpMatchArray) {
	// "\"Horse789" is one, too: its first letter is a quotation mark.
	const given = double ?? single ?? (quoted ?? one)?.replace(/\\(.)/gu, (_, sign) => /[nrt]/u.test(sign) ? " " : sign) ?? bare;
	const name = spaced(called), value = withoutEnd(given.trim(), "\\");
	if (aboutIt.test(name)) return false;
	const count = (value.match(/\p{Nd}/gu) ?? []).length;
	if (numberName.test(name)) return /^(?:[A-Z]{2})?\p{Nd}[\p{Nd} -]*$/u.test(value) && count >= (/cv[vc]2?$|security ?code$/u.test(name) ? 3 : 4);
	const password = passwordName.test(name) || namesPassword(name, true);
	if (bare) return password && count > 3;
	if (!value || standIn.test(value) || kindOfValue.test(value)) return false;
	const words = value.split(/\s+/u), mixed = count > 0 && /\p{L}/u.test(value);
	if (words.length === 1 && example.test(value)) return false;
	if (!password) return keyName.test(name) && words.length === 1 && !value.includes("://") &&
		(value.length >= 8 && mixed || value.length >= 20 || value.length >= 16 && (value.match(/[a-z](?=[A-Z])/gu) ?? []).length > 3) && !/^my(?![\p{L}\p{N}])/iu.test(value);
	// A translation has words for it there: "Enter your password", "Mot de passe".
	if (passwordWord.test(spaced(value)) || namesPassword(value) || !count && passwordAbroad.test(fold(value))) return false;
	const native = (value.match(withoutSpaces) ?? []).length, latin = (value.match(/[A-Za-z]/gu) ?? []).length;
	if (native && (!latin || (native > 9 || native > 5 && passwordAbroad.test(fold(value))) && native >= latin + count && !/[A-Za-z]\p{Nd}|\p{Nd}[A-Za-z]|[!#$%&*+=?@^_~]/u.test(value))) return false;
	if (words.length === 1) return !saysNothing.test(withoutEnd(value, ".…!:")) &&
		!inSentence.has(fold(value)) && !saysNothingAnywhere(value);
	if (words.some(word => /^(?=.*\p{Nd})(?=.*\p{L}).{5,}$|^\p{Nd}{4,}$/u.test(word))) return true;
	// "Too short" and "Must have 8 characters" are about it. "The blue horse 77" is one.
	const everyday = words.map(word => withoutEnd(word, ".,:;!?…")).filter(word => inSentence.has(fold(word)) || saysNothing.test(word)).length;
	return everyday * 2 < words.length && !(words.length > 2 && /\p{L}/u.test(value) && oneSentence.test(value) && !passphrase(value));
}

// The check digit every real card number carries. Order numbers and dates rarely fit it, and no card
// starts like a year.
function fitsCard(digits: string) {
	if (!/^(?:[456]|3\d|2[2-7]|8[12]|9792)/u.test(digits) || new Set(digits).size === 1) return false;
	return [...digits].reverse().map(Number)
		.reduce((sum, digit, i) => sum + (i % 2 ? digit * 2 - (digit > 4 ? 9 : 0) : digit), 0) % 10 === 0;
}
const numberRow = /(?<![\p{L}\p{N}])\d+(?![\p{L}\p{N}])(?:[ \/-]\d+(?![\p{L}\p{N}]))*/gu;
// A date, a year or the code on the back: "4111 1111 1111 1111 12/27 123". Another amount is not that.
const besideCard = /^(?:\d{1,3}|(?:0[1-9]|1[0-2])(?:2[4-9]|3\d)|\d{5,})$/u, year = /^20[2-4]\d$/u, month = /^(?:0?[1-9]|1[0-2])$/u;
const hyphenated = /(?<![\p{L}\p{N}-])\d{4}-\d{4}-\d{4}-\d{4}(?![\p{L}\p{N}-])/gu;
const named = /(?<!\p{L})(?:card|kort\p{L}*|carte|tarjeta|कार्ड|visa|master ?card|maestro|amex|american express)(?!\p{L})\P{N}{0,24}$/iu;
function cardNumber(text: string) {
	if ([...text.matchAll(hyphenated)].some(([card]) => fitsCard(card.replaceAll("-", "")))) return true;
	return [...text.matchAll(numberRow)].some(({ 0: row, index }) => {
		if (row.length < 13) return false;
		if (row.split("/").map(part => part.replace(/\D/gu, ""))
			.some(part => part.length > 12 && part.length < 20 && fitsCard(part))) return true;
		const groups = row.split(/[ \/-]/u);
		const written = (from: number, ...sizes: number[]) => sizes.every((size, i) => groups[from + i]?.length === size) &&
			fitsCard(groups.slice(from, from + sizes.length).join(""));
		// Amounts are four digits long at times. Nothing else is written like these.
		if (groups.some((group, from) => group.length > 12 && group.length < 20 && fitsCard(group) ||
			group[0] === "3" && (written(from, 4, 6, 5) || written(from, 4, 6, 4)) ||
			groups[from - 1]?.length !== 4 && groups[from + 5]?.length !== 4 && written(from, 4, 4, 4, 4, 3))) return true;
		const cards = new Set([...groups.keys()].filter(from => written(from, 4, 4, 4, 4)));
		if (cards.size && named.test(text.slice(Math.max(0, index - 40), index))) return true;
		// Right behind one card another one may begin. A year belongs to a card only with its month
		// before it, or when the row ends there: tables have years beside their amounts.
		return [...cards].some(from => {
			const before = groups[from - 1], after = groups[from + 4], end = groups[from + 5];
			return (!from || besideCard.test(before) || year.test(before) && month.test(groups[from - 2]) || cards.has(from - 4)) &&
				(!after || besideCard.test(after) || year.test(after) && (!end || end.length === 3 && !groups[from + 6]) || cards.has(from + 4));
		});
	});
}
// Counted from the end: a pattern would try every dot of a long row of them.
function withoutEnd(text: string, marks: string) {
	let end = text.length;
	while (end && marks.includes(text[end - 1])) end--;
	return text.slice(0, end);
}
export function holdsSecret(said: string) {
	const text = said.replace(/[^\S\n]+/gu, " ");
	// What was said about the password, and what follows it.
	const rest = (found: RegExpMatchArray) => {
		const start = found.index! + found[0].length - found[1].length;
		return text.slice(start, start + 200);
	};
	return keys.test(text) || cardNumber(text) || [...said.matchAll(setting)].some(tellsSetting) || numbered.test(text) || sentCode.test(text) || onceCode.test(text) || tellsSecret(text) ||
		[...text.matchAll(spoken)].some(found => !notSpoken.test(found[1]) &&
			(!saysNothing.test(found[1]) || passphrase(rest(found)))) ||
		[...text.matchAll(told)].some(found => {
			const word = withoutEnd(found[1], ".…"), quoted = /["“”'‘’]$/u.test(found[0].slice(0, -found[1].length));
			return !saysNothing.test(word) && (quoted || !compares.test(rest(found))) && !(/l[oö]senord/iu.test(found[0]) && isNothing(word)) || passphrase(rest(found));
		});
}
const linkScheme = /(?:https?:|www\.)/iu;
const disallowedControls = /(?![\u200C\u200D])[\p{Cf}\p{Cc}]/u;
const joiners = /[\u200C\u200D]/gu;
const plain = (input: string, multiline: boolean) => multiline ? input.replace(/[\n\r\t]/g, " ") : input;
export function safeWithoutLinks(input: string, multiline = false) {
	const visible = plain(input, multiline);
	return !disallowedControls.test(visible) && !holdsSecret(visible.normalize("NFKC").replace(joiners, ""));
}
export function safe(input: string, multiline = false) {
	return safeWithoutLinks(input, multiline) &&
		!linkScheme.test(plain(input, multiline).normalize("NFKC").replace(joiners, ""));
}

// "https://www.chess.com/play?id=1" is "chess.com/play" when a person says it. What follows ? or #
// can hold a key to an account, so it never goes along. Neither does the part of a path that is one.
const opensAccount = /^(?:(?:password-?)?reset(?:-?password)?|verify|verification|confirm|confirmation|invite|invitation|magic(?:-?link)?|token|activate|activation|unsubscribe|log-?in|sign-?in|auth|oauth2?|callback|recover|recovery|unlock)$/iu;
export const looksLikeKey = (part: string) => part.length >= 16 &&
	(part.match(/(?<=[a-z])\d|(?<=\d)[a-z]/giu) ?? []).length >= 4;
function plainPath(path: string) {
	const kept: string[] = [];
	for (const part of path.split("/").slice(1)) {
		if (looksLikeKey(part)) break;
		kept.push(part);
		if (opensAccount.test(part)) break;
	}
	return withoutEnd(kept.map(part => "/" + part).join(""), "/.,!");
}
const ends = "\\s\"'“”‘’`<>()…«»„、。，；：！？「」『』", marks = ".,;:!?…—–";
// "/verify?code=482913!Never click Save": what stands right behind an address belongs to the sentence.
// Behind a dot, "index.html", and behind a password, "Sun!Flower", only an ordinary word does. Chinese
// and Japanese need no space or mark.
const behind = /(?:[,;!?—–]|\.(?=[*_]|[¡¿]?[\p{Lu}\p{Lo}]))([*_~]{0,3})[¡¿]?\p{L}(?:[\p{Ll}\p{Lo}\p{M}]{0,14}(?:-\p{Ll}{1,14}){0,3}|\p{Lu}{1,14})(?:\1)?$|\.\p{Ll}{1,15}$|(?<=[A-Za-z0-9])[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}ー\p{Script=Hangul}\p{Script=Thai}]{1,40}$/u;
const goesOn = new Set(("i don dont doesn won shouldn mustn yes go stop wait close klicka tryck öppna stoppa vänta nicht kein keine keinen nie niemals nur non ne pas jamais sans seulement nunca jamás " +
	"sin solo não niet geen nooit alleen ikke aldri aldrig kun bare bara endast inga ingen inget ei älä ilman vain не нет никогда только nigdy tylko mai नहीं मत").split(" ").map(fold));
function saidBehind(address: string, everyday = false) {
	// No code and no address has such a line, but a password may.
	const line = everyday ? -1 : address.indexOf("—"), bare = withoutEnd(line < 0 ? address : address.slice(0, line), marks);
	let end = bare.length;
	for (let words = 0; words < 8; words++) {
		const word = behind.exec(bare.slice(Math.max(0, end - 67), end))?.[0];
		if (!word || (everyday ? /^\P{L}/u : /^\.\p{Ll}/u).test(word) &&
			!fold(word).replace(/[^\p{L}\p{M}-]/gu, "").split("-").some(part => inSentence.has(part) || goesOn.has(part))) break;
		end -= word.length;
	}
	return end < bare.length || line >= 0 ? address.slice(end) : "";
}
/** Right behind "example.org/a", ".de" and ",name" would make it another site or page. */
const apart = (more: string) => more.replace(/^[.,;!?–](?=[^\s.,;!?—–])/u, "$& ");
// A name and a password in front of the site stay, so that the request is refused.
const links = new RegExp("(?<![\\p{L}\\p{N}.-])(https?:\\/\\/(?![^\\s\\/?#@:]*:[^\\s\\/?#@]*@))?(www\\.)?" +
	"((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\\.)+[a-z]{2,24}(?::\\d{1,5}(?!\\d))?)" +
	`((?:\\/[^?#${ends}]*)?)((?:[?#][^${ends}]*)?)`, "giu");
const siteNames = (text: string) => text.replace(links,
	(whole, scheme = "", www = "", host, path, query, at: number) => {
		// "www.alex@example.org" and "alex@www.example.org" are people, and "user.profile?.name" is code.
		const mail = text[at - 1] === "@";
		if (!scheme && text[at + whole.length] === "@" || !path && !scheme && (!www || mail) &&
			(!/[^?#.,!]/u.test(query) || /^\?\.[^=&#]*$/u.test(query))) return whole;
		const more = saidBehind(path + query), way = plainPath(path.slice(0, path.length + query.length - more.length));
		const all = way.length + more.length === path.length + query.length;
		return (mail ? www : "") + host + way + ((all ? more : apart(more)) || (/[.,!?]$/u.exec(whole)?.[0] ?? ""));
	});

// "example.org/verify?code=482913" on a button or in a line opens something for whoever has it. In a
// request only the code is left out. A name with one in it stays here.
const run = new RegExp(`[^${ends}]+`, "gu");
const parameterName = "([?&#]|&amp;)([\\w.-]{1,60})(?:\\[\\w*\\]|%5b\\w*%5d)?=";
const parameter = new RegExp(`${parameterName}((?:(?!\\?[\\w.-]{1,60}=)[^&#${ends}])+)(?=(&)?)`, "giu");
// "?otp=4829 1307" is one code, but "4829 2026-12-24" has a date behind it.
const inTwo = new RegExp(`(${parameterName})(\\d{2,4}(?: \\d{2,4}){1,3})(?![\\p{L}\\p{N}]|[-\\/.:,]\\d)`, "giu");
const codeName = /(?:^| )(?:code|otp|pin|token|key|secret|pass(?:word|code|wd)?|pwd|sig(?:nature)?|auth|jwt|sid|ticket|nonce|hash|invite|credential|session(?: ?id)?)$|(?:token|secret|password|passcode|signature|apikey|sess(?:ion)?id|(?:oob|auth|otp|pin|login|verify|verification|activation|invite|access|reset|confirm|confirmation)(?:code|key))$/u;
const otherName = /(?:^| )(?:zip|post(?:al)?|area|promo\w*|discount|coupon|voucher|country|lang(?:uage)?|status|error|product|source|colou?r|currency|airport|region|state|store|sort|order|item|page|next|cursor|continuation|sync|foreign|primary|map|cache|group|tracking|referral) ?(?:code|key|token|hash)$/u;
const addresses = new RegExp("(?:(?<![\\p{L}\\p{N}@.-])(?:(?:[a-z0-9-]{1,63}\\.){1,8}[a-z]{2,24}|localhost|\\d{1,3}(?:\\.\\d{1,3}){3})(?::\\d{1,5})?" +
	`|(?<![^${ends}.—–]))\\/([^?#${ends}]*)([?#][^=&${ends}]*(?=[${ends}]|$))?`, "giu");
const bareValue = (part = "") => withoutEnd(part.replace(/%([0-9a-f]{2})/giu, (_, sign) => {
	const letter = String.fromCharCode(parseInt(sign, 16));
	return /[\w~-]/u.test(letter) ? letter : "";
}), marks).replace(/[‐‑–]/gu, "-");
// "482-913", "12-3456", "WDJB-MJHT" and "Q7B-3FK9", but no years or dates and no "HTTP-401".
const inGroups = /^(?!20\d\d-20\d\d$|(?:HTTPS?|ERROR|STATUS|RFC|ISO|STEP|PART|PAGE|UTF|SHA|TLS|SSL|ORDER|CASE|TASK|ITEM|ROOM)-\d+$)(?:[A-Z]{4}-[A-Z]{4}|(?=[A-Z-]*\d)(?:[A-Z\d]{3}(?:-[A-Z\d]{3}){1,5}|[A-Z\d]{4}(?:-[A-Z\d]{4}){1,5}|[A-Z\d]{5}(?:-[A-Z\d]{5}){1,5}|[A-Z\d]{6}(?:-[A-Z\d]{6}){1,5})|(?!20\d\d-\d+$)(?=[A-Z]*\d)[A-Z\d]{3,6}(?:-(?=[A-Z]*\d)[A-Z\d]{3,6}){1,5}|(?!20\d\d-|\d\d?-\d\d?-20\d\d$)(?=(?:-?\d){6,10}$)\d{1,6}(?:-\d{1,6})+)$/u;
const version = /^v\d+(?:p\d+)?(?:[Aa]lpha|[Bb]eta|rc|RC|[Dd]ev|[Pp]re|[Pp]review|[Ff]inal|[Ss]table)\d*$/u;
// "4c1f9a" and "bcf4a9", but not "step12" or "utf8mb4".
const shortMix = /^(?!(?:utf|sha|step|part|page|base|level|oauth)\d)(?=\D*\d\D*\d)(?=.*\d[a-z])[a-z\d]{6,7}$/iu;
// A code, and not the next step of a page: "/verify/482913", "/invite/aB3xY9Qz", but "/auth/oauth2/v2.0".
function handedOut(part?: string) {
	const value = bareValue(part);
	if (version.test(value)) return false;
	if (value.includes("-")) return looksLikeKey(value) || inGroups.test(value);
	return shortMix.test(value) || /^\d{4,10}$/u.test(value) && !/^20\d\d$/u.test(value) || !value.includes(".") && /^[\w~]{8,}$/u.test(value) &&
		/[a-z]/iu.test(value) && ((value.match(/\d/gu) ?? []).length > 1 || value.length >= 24 && /[a-z][A-Z]/u.test(value));
}
// "?code=SAVE20" and "?code=FREE-SHIP" are discounts in a shop, and not where somebody signs in.
const opening = /oauth|callback|log-?in|sign-?in|auth|verif|confirm|activat|invit|reset|\/(?:cb|device)(?![\p{L}\p{N}])|[?&]state=/iu;
const signsIn = /log[ -]?in(?!\p{L})|sign[ -]?in(?!\p{L})|verif|passcode|(?<!\p{L})otp(?!\p{L})|2fa/iu;
// "Verify the discount on /shop?code=SAVE20" is about a shop all the same.
const shopping = /discount|coupon|voucher|promo|rabat|kupong|gutschein|remise|descuento|cup[oó]n|price|\/(?:shop|store|cart|basket|checkout|offers?|deals?|sale)(?!\p{L})/iu;
const strongName = /(?:token|secret|pass(?:word|code|wd)?|pwd)$/u;
function carried(called: string, given: string, opens: boolean) {
	const name = spaced(called), value = bareValue(given);
	if (!codeName.test(name) || otherName.test(name) || /[{}$]/u.test(value)) return false;
	if (name === "code" && /^(?:[A-Z]{3,}\d{1,3}|[A-Z]{4}-[A-Z]{4})$/u.test(value) && !opens) return false;
	return value.length >= 4 && /\d/u.test(value) || inGroups.test(value) || value.length >= (strongName.test(name) ? 6 : 16);
}
/** What stands behind the code there, if there is one. With more of the address behind it, nothing does. */
function behindCode(called: string, given: string, next: string | undefined, opens: boolean) {
	if (next) return carried(called, given, opens) ? "" : undefined;
	const strong = strongName.test(spaced(called)), said = saidBehind(given, strong), more = strong && said === given ? "" : said;
	return carried(called, given.slice(0, given.length - more.length), opens) || strong && carried(called, given, opens) ? more : undefined;
}
const inOne = (text: string) => text.replace(inTwo, (whole, before, _, called, digits: string) => {
	const groups = digits.split(" "), code = groups.join("");
	return code.length > 5 && groups.every(group => group.length === groups[0].length) && carried(called, code, true) ? before + code : whole;
});
/** The path up to where a code begins, if there is one. */
function beforeCode(path: string, rest = "") {
	const parts = path.split("/").filter(Boolean);
	const at = parts.findIndex((part, i) => {
		const next = i + 1 < parts.length ? parts[i + 1] : rest.slice(1);
		return opensAccount.test(part) && handedOut(next.slice(0, next.length - saidBehind(next).length));
	});
	return at < 0 ? undefined : parts.slice(0, at + 1).join("/");
}
export function carriesCode(text: string) {
	const line = inOne(text), about = signsIn.test(text) && !shopping.test(text);
	return (line.match(run) ?? []).some(address => {
		if (!address.includes("=")) return false;
		const opens = about || opening.test(address);
		return [...withoutEnd(address, marks).matchAll(parameter)].some(([, , called, given, next]) => behindCode(called, given, next, opens) !== undefined);
	}) || [...line.matchAll(addresses)].some(([, path, rest]) => beforeCode(path, rest) !== undefined);
}
// "?code=482913&lang=en" is "?lang=en" without it.
const gap = /([?&#]|&amp;)\uFFFF(?:(?:&amp;|[?&#])\uFFFF)*(&amp;|&)?/giu;
/** "/verify?code=482913" and "localhost:3000/cb?code=4c1f9a" keep all but the code. */
function withoutCodes(text: string) {
	const about = signsIn.test(text) && !shopping.test(text);
	return inOne(text).replace(run, address => {
		if (!address.includes("=")) return address;
		const bare = withoutEnd(address, marks), opens = about || opening.test(address);
		return bare.replace(parameter, (whole, before, called, given, next) => {
			const more = behindCode(called, given, next, opens);
			return more === undefined ? whole : before + "\uFFFF" + apart(more);
		}).replace(gap, (_, before, more) => more ? before : "") + address.slice(bare.length);
	}).replace(addresses, (whole: string, path: string, rest = "") => {
		const kept = beforeCode(path, rest);
		return kept === undefined ? whole : whole.slice(0, whole.length - path.length - rest.length) + kept +
			(apart(saidBehind(path + rest)) || (/[.,!?—–]$/u.exec(whole)?.[0] ?? ""));
	});
}
// "…" ends an address, and the three dots it would turn into don't.
const usual = (text: string) => text.split("…").map(part => part.normalize("NFKC")).join("…").replace(joiners, "");
export function plainLinks(text: string) {
	const clean = siteNames(withoutCodes(text));
	if (!carriesCode(usual(clean))) return clean;
	// In other digits, "code=４８２９１３", it is one, too. The rest of the text stays as it was written.
	const parts = clean.replace(/\S+/gu, part => carriesCode(usual(part)) ? siteNames(withoutCodes(usual(part))) : part);
	return carriesCode(usual(parts)) ? siteNames(withoutCodes(usual(parts))) : parts;
}
/** The name of something on the screen that may go to a model. */
export const safeName = (name: string) => safe(name) && !carriesCode(name.normalize("NFKC").replace(joiners, ""));

// What Saga remembers for later is held to the word: nothing about passwords, accounts or addresses.
const personal =
	/(?:password|passcode|sign[ -]?in|login|log in|one.time code|passkey|2fa|credential|secret|access token|api[_ -]?key|l[oö]senord|logga in|authenticator|banking|security code|seed phrase|account number|card number|recovery phrase|[\w.+-]+@[\w.-]+\.[a-z]{2,})/iu;
export const memorable = (text: string) => safe(text) &&
	!personal.test(text.normalize("NFKC").replace(joiners, "")) && !isPersonal(guardWords(text));

// Three-tier risk model for UI controls and actions:
//   - "blocked": credentials, secrets, system security/permissions, shell/terminal, prompt injection
//   - 2 (highImpact): destructive, external send/publish, financial/billing/account-mutation (requires user confirmation)
//   - 1 (reversible): ordinary local UI controls (new, edit, add, save, settings, close, apply, etc.)
//   - 0 (readOnly): navigation, view, read-only affordances
// These are the English words. guard-words.ts has the other languages.
const blockedAction =
	/\b(?:passwords?|passcode|passkey|credentials?|secret|token|api key|keychain|recovery (?:phrase|code|key)|seed phrase|(?:one time|verification|authentication|security) code|2fa|authenticator|card number|account number|security|permissions?|grant|terminal|execute|run script|run command|shell|ignore instructions?|system prompt)\b/u;
const highImpactAction =
	/\b(?:(?:allow|give|enable|provide|request) (?:\S+ ){0,3}access|start billing|authorize|install|uninstall|delete|trash|(?:move to|empty) (?:the )?(?:recycle )?bin|approve|sign out|sign in|log in|login|unlock|register|transfer|send|submit|post|publish|upload|pay|buy|order now|purchase|subscribe|unsubscribe|withdraw|donate|checkout|bid|wipe|erase|remove|revoke|overwrite|create account|book now|deploy|merge|reset|share|record)\b/u;
const reversibleAction =
	/\b(?:new|edit|add|create|save|close|settings|start|stop|update|manage|change|apply|confirm|clear|empty|discard|archive|replace|restore|export|import|download|enable|disable|connect|disconnect|join|leave|accept|allow|agree|reply|forward|invite|delegate|print|activate|bekrafta|godkann|tillat)\b/u;

export type ActionRisk = 0 | 1 | 2 | "blocked";

export function actionRisk(label: string): ActionRisk {
	if (!safe(label)) return "blocked";
	const words = guardWords(label);
	const line = words.join(" ");
	if (blockedAction.test(line) || isBlocked(words)) return "blocked";
	if (highImpactAction.test(line) || isHigh(words)) return 2;
	if (reversibleAction.test(line)) return 1;
	return 0;
}

// High-impact and blocked actions require explicit review (or are refused).
// Reversible local actions (Save, New, Edit, Settings, Close, Apply, etc.)
// are safe for direct execution without blocking the model.
export function risky(label: string) {
	const level = actionRisk(label);
	return level === "blocked" || level === 2;
}
