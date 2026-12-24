import { strToU8, zipSync } from "fflate";
import { SheetSpec } from "./table.js";

const xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const base = "http://schemas.openxmlformats.org/";
const s = base + "spreadsheetml/2006/main";
const rel = base + "officeDocument/2006/relationships";
const pack = base + "package/2006/";
function string(cell: string, value: string, style = 0) {
	const escaped = value
		.replaceAll("&", "&amp;")
		.replaceAll("<", "&lt;")
		.replaceAll(">", "&gt;");
	return (
		'<c r="' +
		cell +
		'" t="inlineStr" s="' +
		style +
		'"><is><t>' +
		escaped +
		"</t></is></c>"
	);
}
function number(cell: string, value: number, formula = "") {
	if (!Number.isFinite(value)) throw new Error("invalid value");
	return (
		'<c r="' +
		cell +
		'" s="' +
		(formula ? 4 : 3) +
		'">' +
		(formula ? "<f>" + formula + "</f>" : "") +
		"<v>" +
		value +
		"</v></c>"
	);
}
const col = (i: number) => String.fromCharCode(66 + i);
function style(font: number, fill: number, numFmtId = 0) {
	return (
		'<xf numFmtId="' +
		numFmtId +
		'" fontId="' +
		font +
		'" fillId="' +
		fill +
		'" borderId="0" xfId="0" applyNumberFormat="1" applyFont="1" applyFill="1"/>'
	);
}
function base64(bytes: Uint8Array) {
	const alphabet =
		"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
	let encoded = "";
	for (let i = 0; i < bytes.length; i += 3) {
		const value =
			(bytes[i] << 16) | ((bytes[i + 1] ?? 0) << 8) | (bytes[i + 2] ?? 0);
		encoded +=
			alphabet[value >>> 18] +
			alphabet[(value >>> 12) & 63] +
			(i + 1 < bytes.length ? alphabet[(value >>> 6) & 63] : "=") +
			(i + 2 < bytes.length ? alphabet[value & 63] : "=");
	}
	return encoded;
}

// Output-only OOXML. The planner supplies rows and backward references.
// Formula text, locations and styles are exclusively defined here.
export function workbook(json: string) {
	const table = SheetSpec.parse(JSON.parse(json));
	const { title, columns, sample, unit, compare } = table;
	const headings = [...columns, ...(compare ? ["Difference"] : [])];
	const last = col(headings.length - 1);
	const rows: string[] = [];
	const row = (i: number, cells: string[], h = 23) =>
		rows.push(
			'<row r="' +
				i +
				'" ht="' +
				h +
				'" customHeight="1">' +
				cells.join("") +
				"</row>",
		);
	row(1, [string("A1", title, 1)], 32);
	row(2, [
		string("A2", (sample ? "Sample figures in " : "Amounts in ") + unit),
	]);
	row(
		4,
		[
			string("A4", "Category", 2),
			...headings.map((label, j) => string(col(j) + "4", label, 2)),
		],
		25,
	);
	const values: number[][] = [];
	for (const [index, entry] of table.rows.entries()) {
		const [label, kind, a, b] = entry;
		const at = index + 5;
		const inputs: number[] = [];
		const cells = [string("A" + at, label, typeof kind === "number" ? 0 : 5)];
		for (let i = 0; i < columns.length; i++) {
			let value: number,
				formula = "";
			if (typeof kind === "number") value = Number(entry[i + 1]);
			else {
				if (!a || !b) throw new Error("invalid row");
				const x = col(i) + (a + 4),
					y = col(i) + (b + 4);
				if (kind === "sum") {
					value = values
						.slice(a - 1, b)
						.reduce((total, nums) => total + nums[i], 0);
					formula =
						"IF(COUNT(" +
						x +
						":" +
						y +
						")=ROWS(" +
						x +
						":" +
						y +
						"),SUM(" +
						x +
						":" +
						y +
						"),&quot;Input needed&quot;)";
				} else {
					value = values[a - 1][i] - values[b - 1][i];
					formula =
						"IF(COUNT(" +
						x +
						"," +
						y +
						")=2," +
						x +
						"-" +
						y +
						",&quot;Input needed&quot;)";
				}
			}
			cells.push(number(col(i) + at, value, formula));
			inputs.push(value);
		}
		if (compare)
			cells.push(
				number(
					"D" + at,
					inputs[1] - inputs[0],
					"IF(COUNT(B" +
						at +
						":C" +
						at +
						")=2,C" +
						at +
						"-B" +
						at +
						",&quot;Input needed&quot;)",
				),
			);
		values.push(inputs);
		row(at, cells);
	}
	const files: Record<string, Uint8Array> = {};
	function file(path: string, body: string) {
		files[path] = strToU8(xml + body);
	}
	file(
		"[Content_Types].xml",
		'<Types xmlns="' +
			pack +
			'content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/>' +
			["workbook", "styles", "worksheets/sheet1"]
				.map(
					(part, i) =>
						'<Override PartName="/xl/' +
						part +
						'.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.' +
						["sheet.main", "styles", "worksheet"][i] +
						'+xml"/>',
				)
				.join("") +
			"</Types>",
	);
	const relations = (pairs: string[][]) =>
		'<Relationships xmlns="' +
		pack +
		'relationships">' +
		pairs
			.map(
				([type, target], i) =>
					'<Relationship Id="rId' +
					(i + 1) +
					'" Type="' +
					rel +
					"/" +
					type +
					'" Target="' +
					target +
					'"/>',
			)
			.join("") +
		"</Relationships>";
	file("_rels/.rels", relations([["officeDocument", "xl/workbook.xml"]]));
	file(
		"xl/_rels/workbook.xml.rels",
		relations([
			["worksheet", "worksheets/sheet1.xml"],
			["styles", "styles.xml"],
		]),
	);
	file(
		"xl/workbook.xml",
		'<workbook xmlns="' +
			s +
			'" xmlns:r="' +
			rel +
			'"><sheets><sheet name="' +
			(sample ? "Sample" : "Worksheet") +
			'" sheetId="1" r:id="rId1"/></sheets><calcPr calcId="171027" fullCalcOnLoad="1"/></workbook>',
	);
	const palette = ["FF233047", "FFFFFFFF", "FF00675D"];
	const fonts = palette.map(
		(color, i) =>
			"<font>" +
			(i ? "<b/>" : "") +
			'<sz val="11"/><color rgb="' +
			color +
			'"/><name val="Arial"/></font>',
	);
	const fills = ["FF174E57", "FFE2F4F2"].map(
		(c) =>
			'<fill><patternFill patternType="solid"><fgColor rgb="' +
			c +
			'"/><bgColor indexed="64"/></patternFill></fill>',
	);
	file(
		"xl/styles.xml",
		'<styleSheet xmlns="' +
			s +
			'"><fonts count="3">' +
			fonts.join("") +
			'</fonts><fills count="4"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>' +
			fills.join("") +
			'</fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="6">' +
			[
				style(0, 0),
				style(1, 2),
				style(1, 2),
				style(0, 0, 4),
				style(2, 3, 4),
				style(2, 3),
			].join("") +
			'</cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>',
	);
	file(
		"xl/worksheets/sheet1.xml",
		'<worksheet xmlns="' +
			s +
			'"><sheetViews><sheetView showGridLines="0" workbookViewId="0"><pane ySplit="4" topLeftCell="A5" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols><col min="1" max="1" width="42" customWidth="1"/><col min="2" max="5" width="22" customWidth="1"/></cols><sheetData>' +
			rows.join("") +
			'</sheetData><mergeCells count="1"><mergeCell ref="A1:' +
			last +
			'1"/></mergeCells></worksheet>',
	);
	return base64(zipSync(files, { level: 1 }));
}
