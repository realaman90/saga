import { guardWords, isBlocked, isHigh, isNothing, isPersonal, tellsSecret } from "./guard-words.js";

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
const longNumber = /(?<![\p{L}\p{N}])\d(?:[ -]?\d){12,18}(?![\p{L}\p{N}])/gu;
const secretName =
	"(?:pass(?:word|code)s?|pin(?: code| number)?|security code|cvv|cvc|(?:one.time|verification|authentication|2fa|login|recovery|backup) (?:pass)?(?:code|key|phrase)|seed phrase|access token|api[ _-]?key|(?:client |private |secret )(?:key|secret|token)|l[oö]senord(?:et)?|card number|account number)";
// "Your password is wrong" tells nobody the password.
const saysNothing =
	/^(?:wrong|incorrect|invalid|required|needed|necessary|mandatory|optional|too|not|no|missing|expired|weak|strong|reset|saved|stored|correct|right|hidden|empty|blank|safe|secure|protected|the|an?|in|on|at|for|from|with|by|of|to|never|always|used|case|different|same|gone|forgotten|being|been|set|changed|updated|sent|shown|displayed|here|there|below|above|under|next|asked|entered|accepted|what|where|when|why|how|if|and|or|but|fel|inte|sparat|f[oö]r|p[aå]|s[aå]|en|ett|[•●∙·*.…_-]+)$/iu;
const told = new RegExp(`(?<![\\p{L}\\p{N}])${secretName}\\s*(?:(?:is|are|was|är)\\s*:?|[:=])\\s*["“”'‘’]?([^\\s"“”'‘’,;!?]+)`, "giu");
const numbered = new RegExp(`(?<![\\p{L}\\p{N}])${secretName}[ #:]*\\d(?:[ -]?\\d){2,}|pass(?:word|code)[^\\s\\p{L}]*\\d|pass(?:word|code) (?=\\S*\\d)(?=\\S*[a-z])\\S{5,}`, "iu");

// "482913 is your login code", "your code is 482913" and "type my password sunflower" say it another
// way round. A zip code or a promo code opens nothing.
const otherCode = "(?!(?:zip|postal|post|area|promo\\p{L}*|discount|coupon|voucher|country|dress|source|error|status|product|referral|colou?r|bar|qr|order|booking|tracking|reservation)(?!\\p{L}))";
const sentCode = new RegExp(`(?<![\\p{L}\\p{N}.,-])(?:\\d{3}[ -]?\\d{1,5}|\\d{2}(?:[ -]\\d{2}){2,}) (?:is|är) (?:(?:your|din) (?:${otherCode}\\S+ ){0,3}(?:pass)?(?:code|kod|pin)|(?:my|the|your) ${secretName})(?!\\p{L})|(?<!\\p{L})your (?:${otherCode}\\S+ ){0,3}code\\s*(?:is|:)\\s*\\d{3}[ -]?\\d{1,5}(?!\\p{N})`, "iu");
const spoken = /(?<!\p{L})(?:type|enter|use|write|put|paste|fill|input|try|add)(?: in)? (?:(?:my|the|this|his|her|our|their) )?(?:\S+ )?(?:password|passcode|pin|l[oö]senord(?:et)?) ["“'‘]?([^\s"“”'‘’,;.!?]+)/giu;
const notSpoken = /^(?:fields?|box(?:es)?|managers?|page|screen|section|prompt|input|please|again|now|then|into|instead|hint|rules?|policy|generator|settings|code|number|tab|button|link|option|autofill|help|you|i|we|it|that|this|which|saved|as|one|once|after|before|because|using|via|while|until|since|first|last|twice|automatically|manually|correctly|protection|reset|over|out|up|so)$/iu;

// The check digit every real card number carries. Order numbers and dates rarely fit it.
function cardNumber(text: string) {
	return [...text.matchAll(longNumber)].some(([found]) => {
		const digits = [...found].filter(c => c >= "0" && c <= "9").map(Number).reverse();
		if (new Set(digits).size === 1) return false;
		return digits.reduce((sum, digit, i) => sum + (i % 2 ? digit * 2 - (digit > 4 ? 9 : 0) : digit), 0) % 10 === 0;
	});
}
export function holdsSecret(text: string) {
	return keys.test(text) || cardNumber(text) || numbered.test(text) || sentCode.test(text) || tellsSecret(text) ||
		[...text.matchAll(spoken)].some(([, value]) => !notSpoken.test(value) && !saysNothing.test(value)) ||
		[...text.matchAll(told)].some(([all, value]) => {
			const word = value.replace(/[.…]+$/u, "");
			return !saysNothing.test(word) && !(/l[oö]senord/iu.test(all) && isNothing(word));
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
	return kept.map(part => "/" + part).join("").replace(/[/.,!]+$/u, "");
}
export const plainLinks = (text: string) => text.replace(
	/(?<![\p{L}\p{N}@.-])(?:https?:\/\/)?(?:www\.)?((?:[a-z0-9](?:[a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,24})((?:\/[^\s?#"'“”‘’<>()]*)?)((?:[?#][^\s"'“”‘’<>()]*)?)/giu,
	(whole, host, path, query) => path || /[^?#.,!]/u.test(query) || /^(?:https?:|www\.)/iu.test(whole)
		? host + plainPath(path) + (/[.,!?]$/u.exec(whole)?.[0] ?? "") : whole);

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
