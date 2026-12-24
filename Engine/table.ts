import { z } from "zod";
import { safe } from "./safety.js";

// Model describes data and backward references only. The signed builder owns
// the formulas, file name, storage location and application selection.
const caption = z
	.string()
	.trim()
	.min(1)
	.max(38)
	.refine((v) => safe(v) && /^[\p{N}\p{L}][\p{L}\p{N} &'(),.%–-]*$/u.test(v));
const number = z.number().finite().min(-1e10).max(1e10);
const ref = z.number().int().positive().max(24);
export const SheetSpec = z
	.object({
		title: caption,
		unit: caption.refine((v) => v.length <= 12),
		sample: z.boolean(),
		columns: z
			.array(caption.refine((v) => v.length <= 16))
			.min(1)
			.max(4),
		rows: z
			.array(
				z.union([
					z.tuple([caption, z.enum(["sum", "diff"]), ref, ref]),
					z.tuple([caption, number]).rest(number),
				]),
			)
			.min(2)
			.max(24),
		compare: z.boolean().default(false),
	})
	.strict()
	.refine(({ rows, columns, compare }) => {
		if (compare && columns.length !== 2) return false;
		return rows.every((row, i) => {
			if (typeof row[1] === "number") return row.length === columns.length + 1;
			const [, op, a, b] = row;
			if (!a || !b || a > i || b > i || a === b) return false;
			return (
				op === "diff" ||
				(a < b && rows.slice(a - 1, b).every((r) => typeof r[1] === "number"))
			);
		});
	});
