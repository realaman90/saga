import assert from "node:assert/strict";
import test from "node:test";
import { build } from "esbuild";

const { outputFiles } = await build({
	entryPoints: [new URL("../Engine/safety.ts", import.meta.url).pathname],
	bundle: true, format: "esm", write: false, logLevel: "silent",
});
const { carriesCode, holdsSecret, plainLinks, safe, safeName } = await import(
	`data:text/javascript;base64,${Buffer.from(outputFiles[0].text).toString("base64")}`);

// Tests/PrivateValueChecks.swift has the same sentences.
const secret = {
	cards: [
		"Write 4111 1111 1111 1111 12/27 in the box",
		"4111111111111111 12/27 123",
		"12/27 4111 1111 1111 1111",
		"Card 12-2026 4111-1111-1111-1111 739",
		"3782 822463 10005 11/28",
		"4111 1111 1111 1111 1227",
		"4111 1111 1111 1111 2027",
		"01/2029 4111 1111 1111 1111",
		"4111 1111 1111 1111 5555 5555 5555 4444",
	],
	codes: [
		"Your OTP is 482913",
		"OTP: 482 913",
		"OTP 482913",
		"My OTP is 482913",
		"OTP for Klarna is 482913",
		"482913 is your OTP",
		"482913 is the OTP for your payment",
		"My code is 482913",
		"Copy code 482 913",
		"OTP: 1234-5678",
		"4111111111111111 2027 5555555555554444 2028",
		"3782 822463 10005 7391 11/28",
		"My password is ‘correct horse battery staple’",
		"Type my passphrase correct horse battery staple",
		"My password is “easier”",
		"Your SMS code is 482913 Seconds remaining: 15",
		"Copy code 482913 10:45",
		"My password is “hard to guess 47”",
		"Card 4111-1111-1111-1111 9876 (PIN)",
		"Card 4000 0000 0000 0000 006 12/27",
		"Your sign-in code is 482913AB",
		"Your SMS code is 482913 Tokens expire in 5 minutes",
		"My API key isAbC123XY",
		"12-34-56-78-90-12-34-56-78 is your recovery code",
		"My PIN is482913",
		"Card 4111 1111 1111 1111 5117",
		"Visa: 4111 1111 1111 1111 2572 8451",
		"4760-8784 is your login code",
		"Copy code ٤٨٢٩١٣",
		"My code is 482913, please type it",
	],
	phrases: [
		"My password is correct horse battery staple",
		"Password: right river stone cloud",
		"My password is correct horse battery staple and then click save",
		"Type my password correct horse battery staple",
		"The password is “safe purple monkey dishwasher”",
		"My passphrase is purple monkey dishwasher stone",
		"Mitt lösenord är rätt häst batteri klammer",
	],
	settings: [
		`{"password": "sunflower7"}`,
		`"password": "sunflower"`,
		`"password": "blue horse"`,
		`"password" : "correct horse battery staple"`,
		`'password': 'sunflower7',`,
		`"db_password": "sunflower"`,
		`"dbPassword": "sunflower"`,
		`"smtp-password": "sunflower"`,
		`"new_password": "my dog rex 77"`,
		`"password": "the blue horse 77"`,
		`"password": "東京9!Zebra"`,
		`"password": "\\"Horse789"`,
		`"password": "Horse\\"789"`,
		`"पासवर्ड": "sunflower7"`,
		`"pinNumber": "4829"`,
		`"pin": "٤٨٢٩"`,
		`"pin": "４８２９"`,
		`"apiKey": "1iGVxxxxWpXS45GxXbrP5"`,
		`{"data":"{\\"password\\":\\"Horse789\\"}"}`,
		`{"a":"{\\"b\\":\\"{\\\\\\"password\\\\\\":\\\\\\"Horse789\\\\\\"}\\"}"}`,
		`"apiKey": "123XYZ\\\\test456"`,
		`"password": "Default Unique#42"`,
		`"password": "小猫喜欢吃鱼A7!"`,
		`DB_PASSWORD=sunflower7`,
		`mail.password: sunflower7`,
		`config["password"] = "sunflower"`,
		`'password' => 'sunflower',`,
		`{\\"password\\": \\"sunflower\\"}`,
		`{“password”: “sunflower”}`,
		`"user": "anna", "password": "sunflower", "port": 5432`,
		`"password": 482913`,
		`"pin": "4829"`,
		`"pinCode": 4829`,
		`"cvv": "739"`,
		`"otp": "482913"`,
		`"accountNumber": "1234 5678 90"`,
		`'api_key': 'abcdef123456'`,
		`"apiKey": "abcdef123456"`,
		`"clientSecret": "Qx7_pLm2vRt9"`,
		`"access_token": "Qx7-pLm2vRt9"`,
		`"token": "a8f3k2m9x7q4"`,
		`"lösenord": "solros"`,
		`"passwort": "sonne"`,
		`"password": "parola123"`,
		`"salasana": "auringonkukka"`,
		`"password": "sunflower7`,
	],
};
const ordinary = {
	numbers: [
		"2019 2020 2021 2022 2023 2024 2025 2026",
		"1998 1999 2000 2001 2002 2003",
		"2026-12-22 2026-12-23 2026-12-24",
		"4500 4600 4700 4800 4900 5000 5100 5200",
		"Row 1234 5678 9012 3456 7890 1234",
		"5 10 15 20 25 30 35 40 45 50 55 60",
		"Call me at 08 123 456 78 or 070 123 45 67",
		"Order 1234567890123456",
		"2026 3000 3100 3200 3300 2027 3400 3500 3600 3700",
		"24/12/2026 070-123 45 67",
	],
	codes: [
		"Erlang/OTP 27.2.1 is out",
		"What is an OTP?",
		"The OTP is valid for 10 minutes",
		"Your OTP was sent to your phone",
		"Copy code",
		"Copy code 12 lines",
		"My booking code is 48291",
		"My zip code is 90210",
		"Copy code 415-555-0123",
		"Copy code 2026-12-24",
		"Copy code 415 555 0123",
		"Copy code 2026 12 24",
		"Copy code 1000 lines",
		"Password issued yesterday",
		"Lösenord ärende",
		"Pin Artist",
		"The passcode area is locked",
		"My code is 120000 lines long",
		"My code is 1024 bytes larger than before",
		"My code is 1024.5 bytes",
		"Your code is 300 seconds slower",
		"100 2026 3000 3100 3200 3300 2027 200",
		"Password: Choose a new password",
		"My password is hard to remember",
	],
	sentences: [
		"Your password is wrong please try again",
		"The password is required before we continue",
		"My password is not working since yesterday",
		"Your password is too weak",
		"Your password is stored safely",
		"Your password is weak consider adding more symbols",
		"My password is always getting rejected somehow",
		"Your password is incorrect although typed correctly",
		"The password is saved somewhere inside Chrome",
		"Password: required field marked below",
		"Password: hidden show forgot reset",
		"Use the password manager autofill button instead",
		"Enter the password shown on the other screen",
		"Type my password again",
		"The password is right here in my notes",
		"A passphrase is safer than a password",
		"Help me resolve this passphrase issue",
		"Fix password issues",
		"My password isn't working",
		"A passphrase is easier to remember than a password",
		"Passphrase: Enter your passphrase",
		"Password: Enter your password",
		"Your password is wrong despite repeated retries",
		"The password is hidden behind four dots",
		"My code is 1000 lines long",
		"My code is 1024 bytes long",
		"Explain why my code is 1000x slower",
		"Mitt lösenord är fel försök igen senare",
		"Lösenordet är sparat sedan förra veckan",
	],
	settings: [
		`"password": ""`,
		`"password": "Password"`,
		`"password": "Enter your password"`,
		`"password": "Your password must have 8 characters"`,
		`"password": "required"`,
		`"password": "string"`,
		`"password": "••••••••"`,
		`"password": "********"`,
		`"password": "${"$"}{DB_PASSWORD}"`,
		`"password": "{{ password }}"`,
		`"password": "<your password>"`,
		`"password": "process.env.DB_PASSWORD"`,
		`"password": "Ange ditt lösenord"`,
		`"password": "Mot de passe"`,
		`"password": "Salasana"`,
		`"password": "Contraseña"`,
		`"password": "oublié"`,
		`"password": "Passwort"`,
		`"password": "パスワードを入力"`,
		`"password": "비밀번호"`,
		`"password": "YOUR_PASSWORD"`,
		`"password": "varchar(255)"`,
		`"password": "TEXT NOT NULL"`,
		`"password": "varchar(255) NOT NULL DEFAULT ''"`,
		`"password": "パスワードは8文字以上のASCII文字"`,
		`"password": "密码至少8位，含ASCII"`,
		`"password": "%1$s"`,
		`"apiKey": "xxxx-xxxxxxxxxxxx"`,
		`"password": "iCloudパスワードを入力"`,
		`"password": "string | null"`,
		`"password": "パスワードは8文字以上"`,
		`"password": "Au moins 8 caractères"`,
		`"password": "कम से कम 8 अक्षर"`,
		`"password": "Invalid format"`,
		`"password": "Too short"`,
		`"password": "******** (hidden)"`,
		`"password": {"type": "string", "minLength": 8}`,
		`"password": true, "email": "text"`,
		`"password", "email", "name"`,
		`"type": "password", "name": "secret"`,
		`"forgotPassword": "Forgot it?"`,
		`"showPassword": "Visa"`,
		`"passwordHint": "Animal and year"`,
		`"passwordMinLength": 1024`,
		`"token": "identifier"`,
		`"nextToken": "page two"`,
		`"tokens": 4096, "max_tokens": 128000`,
		`"secret": "Family recipe"`,
		`"apiKey": "YOUR-API-KEY-1"`,
		`"pin": "13", "led": "A0"`,
		`"spin": "1234"`,
		`"accountNumber": "Account number"`,
		`"key": "value", "code": "SE"`,
	],
};
// An address that opens something for whoever has it. On a button it stays on the Mac.
const opening = [
	"example.org/verify?code=482913",
	"https://example.org/verify?code=482913",
	"www.example.org/?token=aB3xY9QzLm",
	"Open example.org/reset?email=a&resetToken=aB3xY9QzLm now",
	"example.org/cb#access_token=Qx7pLm2vRt9",
	"localhost:3000/cb?code=4c1f9a",
	"…/verify?code=482913",
	"example.org/verify/482913",
	"example.org/invite/aB3xY9Qz",
	"/invite/aB3xY9Qz",
	"/verify?code=%34%38%32%39%31%33",
	"/verify/482-913",
	"/verify/12%2D3456",
	"/verify?user_code=WDJB-MJHT",
	"/login?next=/verify?code=482913",
	"/verify/482913?lang=en",
	"/verify?code=482–913",
	"/verify/bcf4a9",
	"/reset/mqz3p1d",
	"/device?code=WDJB-MJHT",
	"/invite/Q7B-3FK9",
	"/login?pwd=Sun!Flower",
	"Use the login link /continue?code=KPM295",
	"LOCALHOST:3000/verify/482913",
	"/login?user=amy&AMP;code=482913",
	"example.org/activate/WDJB-MJHT",
	"example.org/verify/4c1f9a",
	"example.org/oauth/callback?code=ABC123&state=checkout",
	"/invite/a1b2c3d4-abcde😀",
	"…/verify/482913",
	"example.org/reset-password/0f8fad5b-d9cb-469f-a165-70867728950e",
	"example.org/magic-link?a8f3k2m9",
	"example.org/a?x=1&amp;otp=482913",
	"files.example.org/a.pdf?X-Amz-Signature=5d2f8a1c9b3e",
	"example.org/login?password=sunflower",
	"example.org/verify?code=482913.",
];
const everyday = [
	"example.org", "chess.com/play?id=1", "example.org/search?q=honey+recipes&page=2",
	"youtube.com/watch?v=dQw4w9WgXcQ", "example.org/?zip_code=90210", "example.org/?promoCode=SAVE20",
	"example.org/?country_code=0046", "example.org/list?pageToken=CAUQAA22", "github.com/a/b/issues?state=open",
	"example.org/login?next=/home", "example.org/auth/google", "example.org/auth/oauth2/v2.0/authorize",
	"example.org/verify/how-to-verify-your-email-address-in-2026", "example.org/confirm/2026", "example.org/keyboard?monkey=1234",
	"example.org/verify", "Enter the code", "Is it ?code=", "example.org/?code={code}", "user.profile?.name", "Secrets.swift#L42",
	"a ? b : c", "Verification code", "example.org/products/482913", "shop.example.org/lookup?code=SAVE20", "src/auth/session1234.ts", "/Users/demo/login/index2024.html", "example.org/sort?sort_key=date2",
	"example.org/auth/v2beta1/user", "example.org/confirm/step12", "example.org/confirm/2025-2026", "example.org/verify/your-email",
	"/auth/HTTP-401/help", "Check /confirm/ORDER-1234/details", "Check localhost:3000/auth/v2Beta1/user", "Compare /auth/v10beta and /auth/v11beta", "Test /auth/v1pre2/logout, not /auth/v1p1beta1/login", "Verify the discount on /shop?code=SAVE20", "Open /checkout?code=SAVE20—never click Pay", "/auth/utf8mb4/index", "Confirm the price on /shop?code=SAVE20", "Apply the coupon /checkout?code=FREE-SHIP", "/confirm/24-12-2026",
];
// In what somebody asks only the code is left out.
const cleaned = [
	["Open example.org/verify?code=482913", "Open example.org/verify"],
	["Press continue on https://example.org/verify?otp=482913", "Press continue on example.org/verify"],
	["Open localhost:3000/cb?code=4c1f9a now", "Open localhost:3000/cb now"],
	["Open /verify?code=482913", "Open /verify"],
	["See …/verify/482913.", "See …/verify."],
	["Open 127.0.0.1:8080/invite/aB3xY9Qz/join", "Open 127.0.0.1:8080/invite"],
	["Open localhost:3000/list?page=2", "Open localhost:3000/list?page=2"],
	["What is /auth/oauth2/v2.0 for?", "What is /auth/oauth2/v2.0 for?"],
	["Open /verify?code=482913&lang=en", "Open /verify?lang=en"],
	["Open /a?x=1&amp;otp=482913&amp;y=2#top", "Open /a?x=1&amp;y=2#top"],
	["Open /verify/482913?otp=483291&lang=en", "Open /verify?lang=en"],
	["Open /verify?otp=483291&code=４８２９１３", "Open /verify"],
	["Open /verify?otp=4829 1307", "Open /verify"],
	["Open /invite/東1京2東-abcdefgh😀", "Open /invite/東1京2東-abcdefgh😀"],
	// Not a word of what was asked gets lost, also with no space in between.
	["Open /verify?code=482913—never click Save", "Open /verify—never click Save"],
	["Open https://example.org/verify?code=482913—never click Save", "Open example.org/verify—never click Save"],
	["Open example.org/verify?code=482913,never click Save", "Open example.org/verify, never click Save"],
	["Open /verify/482913,don't click Save", "Open /verify, don't click Save"],
	["Open example.org/verify?code=482913.Never click Save", "Open example.org/verify. Never click Save"],
	["Open example.org/verify?code=482913!NEVER click Save", "Open example.org/verify! NEVER click Save"],
	["Open example.org/docs/index.html?x=1 now", "Open example.org/docs/index.html now"],
	["Open /verify?code=482913—कभी Save मत दबाओ", "Open /verify—कभी Save मत दबाओ"],
	["打开/verify?code=482913不要点击保存", "打开/verify不要点击保存"],
	["https://example.org/verify?code=482913を開いて、保存しないで", "example.org/verifyを開いて、保存しないで"],
	["Öffne example.org/datei?id=42—nicht löschen!", "Öffne example.org/datei—nicht löschen!"],
	["Öffne example.org/datei?id=42,nicht löschen!", "Öffne example.org/datei, nicht löschen!"],
	["Öffne /login?password=Sonne77!nicht speichern", "Öffne /login! nicht speichern"],
	["打开/login?pwd=Sonne77不要保存", "打开/login不要保存"],
	["Läs /shop?code=SAVE20…spara inte filen", "Läs /shop?code=SAVE20…spara inte filen"],
	["Open https://example.org/doc?id=7.Never—ever—click Pay.", "Open example.org/doc. Never—ever—click Pay."],
	["Open https://example.org?ref=example.de and upload the file.", "Open example.org. de and upload the file."],
	["Open example.org/verify?code=482913.no", "Open example.org/verify. no"],
	["Read https://example.org/doc?id=7–**never** send it.", "Read example.org/doc– **never** send it."],
	["Open /verify?code=482913,*never* click Save", "Open /verify, *never* click Save"],
	["Open /login?pwd=Sonne77!__never__ save it", "Open /login! __never__ save it"],
	["Open /verify?code=482913.de&lang=en", "Open /verify?lang=en"],
	["Open https://example.org/login?password=!Remember*", "Open example.org/login"],
	["Open /login?password=!Never", "Open /login"],
	["打开 /verify?code=482913不要分享到#general", "打开 /verify不要分享到#general"],
	["Open the one-time login link /verify/V7PRE9", "Open the one-time login link /verify"],
	["Open https://example.org/export?fields=id,name,email—show me the first row.", "Open example.org/export, name,email—show me the first row."],
	["Read https://example.org/doc?id=7–**never send** it.", "Read example.org/doc– **never send** it."],
	["Read https://example.org/doc?id=7.**never** send it.", "Read example.org/doc. **never** send it."],
	["Read https://example.org/doc?id=7._Never_ click Save.", "Read example.org/doc. _Never_ click Save."],
	["Look at example.org/photo.JPG and example.org/a/b.html", "Look at example.org/photo.JPG and example.org/a/b.html"],
	["Open /login?pwd=abc!never save it", "Open /login! never save it"],
	["Open /verify?code=482913—read-only, please.", "Open /verify—read-only, please."],
	["Open /verify?code=482913,read-only please.", "Open /verify, read-only please."],
	["Find /verify?code=482913—2026-03-16 in the logs", "Find /verify—2026-03-16 in the logs"],
	["Open /login?pwd=Sun!Flower", "Open /login"],
	["Open /login?pwd=Sunflower77!Rain,then stop", "Open /login, then stop"],
	["Find /verify?code=4829 2026-03-16 in the logs", "Find /verify 2026-03-16 in the logs"],
	["Type “①” on /verify?code=４８２９１３", "Type “①” on /verify"],
	["Apply the coupon example.org/checkout?code=FREE-SHIP", "Apply the coupon example.org/checkout"],
];

for (const [kind, lines] of Object.entries(secret)) test(`${kind} that are secret stay on the Mac`, () => {
	for (const line of lines) for (const text of [line, "Notes – " + line, line.toUpperCase()]) {
		assert.ok(holdsSecret(text) && !safe(text), text);
	}
});
for (const [kind, lines] of Object.entries(ordinary)) test(`ordinary ${kind} are not taken for a secret`, () => {
	for (const line of lines) assert.ok(!holdsSecret(line) && safe(line), line);
});
test("a name with an address that opens something stays on the Mac", () => {
	for (const line of opening) assert.ok(carriesCode(line) && !safeName(line), line);
	for (const line of everyday) assert.ok(!carriesCode(line) && safeName(line), line);
	// Somebody who says such an address isn't refused. Only the code is left out.
	for (const [said, clean] of cleaned) {
		assert.equal(plainLinks(said), clean);
		assert.ok(!holdsSecret(clean) && !carriesCode(clean), clean);
	}
	for (const line of opening) assert.ok(!carriesCode(plainLinks(line)), plainLinks(line));
	// A key without a digit is one by its letters.
	assert.ok(holdsSecret(`"apiKey": "AbCDefGhIjKlmNOP"`) && !holdsSecret(`"apiKey": "someLongNameHere"`));
});
test("whatever is asked, no code goes along and no other word gets lost", () => {
	const codes = ["482913", "482-913", "aB3xY9QzLm", "４８２９１３", "WDJB-MJHT", "12%2D3456", "4c1f9a", "sunflower77", "4829 1307"];
	const sites = ["", "…", "localhost:3000", "example.org", "https://example.org", "https://www.example.org:8443"];
	const ways = ["/verify", "/invite", "/reset-password", "/oauth/callback", "/login"];
	const queries = ["?code=", "?lang=en&otp=", "?x=1&amp;token=", "#reset_token=", "/"];
	const more = ["", "&lang=en", "&amp;lang=en", "#top", "&otp=771204"], between = [" ", "—", ",", ", ", ". ", "!", "; ", "\n", ") ", "” ", "。"];
	const flat = text => decodeURIComponent(text.normalize("NFKC")).replace(/[^\p{L}\p{N}]/gu, "");
	for (const code of codes) for (const site of sites) for (const way of ways) for (const query of queries) {
		if (query === "/" && code.includes(" ")) continue;
		for (const last of more) for (const mark of between) {
			if (query === "/" && last.startsWith("&")) continue;
			const text = "Go to (" + site + way + query + code + last + mark + "never click Save", clean = plainLinks(text);
			assert.ok(clean.startsWith("Go to (") && clean.endsWith("never click Save"), `${text} → ${clean}`);
			assert.ok(!flat(clean).includes(flat(code)) && !clean.includes("771204"), `${text} → ${clean}`);
		}
	}
});
test("a name and a password in front of a site are never sent", () => {
	for (const text of ["Read https://jane.doe:Horse789@example.org/docs", "Read https://www.jane.com:Horse789@example.org/docs?x=1"]) assert.ok(!safe(plainLinks(text)), text);
});
test("rows of years and amounts are no cards", () => {
	const row = (from, count, step) => Array.from({ length: count }, (_, i) => from + i * step).join(" ");
	for (let year = 1990; year <= 2035; year++) for (let count = 5; count <= 12; count++) {
		assert.ok(!holdsSecret(row(year, count, 1)), row(year, count, 1));
	}
	// One in a hundred may look like one. Without a rule for what stands beside a card it was one in four.
	let taken = 0, all = 0;
	for (let from = 1000; from < 9000; from += 37) for (const step of [10, 50, 100, 125]) {
		if (from + step * 11 > 9999) continue;
		all++;
		if (holdsSecret(row(from, 12, step))) taken++;
	}
	assert.ok(taken * 50 < all, `${taken} of ${all}`);
});
test("a very long text takes no time", () => {
	for (const text of ["4500 ", "9999 4111 1111 1111 1111 ", "password is wrong ", "copy code 123 ", "otp for a b c ", "12 "]) {
		const start = performance.now();
		holdsSecret(text.repeat(100_000 / text.length));
		assert.ok(performance.now() - start < 400, `${text}: ${performance.now() - start} ms`);
	}
	for (const text of [`Passphrase is${" ".repeat(100_000)}?`, `Passphrase: ${".".repeat(100_000)}x`, `example.org/${"/".repeat(100_000)}x`,
		"?code=SAVE20 ".repeat(8000), "?code=SAVE20".repeat(8000), `https://${":".repeat(100_000)}`]) {
		const start = performance.now();
		holdsSecret(text);
		plainLinks(text);
		carriesCode(text);
		assert.ok(performance.now() - start < 400, `${text.slice(0, 15)}: ${performance.now() - start} ms`);
	}
});
test("an address with a port loses what opens an account, too", () => {
	for (const [text, plain] of [
		["Open https://example.org:8443/verify?code=482913 now", "Open example.org:8443/verify now"],
		["example.org:8443?code=482913", "example.org:8443"],
		["Open https://example.org:8443", "Open example.org:8443"],
		["Meet me at example.org:30", "Meet me at example.org:30"],
		["Mail alex@www.example.org", "Mail alex@www.example.org"],
		["Search for user.profile?.name", "Search for user.profile?.name"],
		["Open example.org?.view=grid&code=482913", "Open example.org"],
		["Mail www.alex.smith@example.org", "Mail www.alex.smith@example.org"],
		["Open alex@example.org/verify?code=482913", "Open alex@example.org/verify"],
	]) assert.equal(plainLinks(text), plain);
});
