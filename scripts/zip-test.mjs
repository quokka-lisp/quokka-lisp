// The archive an exported system is saved as (crates/quokka-wasm/www/zip.js,
// #329), read back by following the format from its end, as an unpacker
// does. Run with `node scripts/zip-test.mjs [OUT.zip]`; given a name, the
// archive is also written there, for `unzip -t`.

import { writeFileSync } from "node:fs";
import { crc32, staysInside, zip } from "../crates/quokka-wasm/www/zip.js";

let failed = false;
function check(what, ok) {
  if (!ok) { failed = true; console.error(`FAILED: ${what}`); }
}

// The check value every description of this CRC gives.
check("the CRC of 123456789", crc32(new TextEncoder().encode("123456789")) === 0xcbf43926);
check("the CRC of nothing", crc32(new Uint8Array(0)) === 0);

for (const name of ["hop/hop.lisp", "a.b..c/x", "hop"]) check(`${name} stays inside`, staysInside(name));
for (const name of ["../x", "hop/../../x", "/etc/x", "hop//x", "", "./x", "C:/x", "a\\\\b", "x\0"]) {
  check(`${JSON.stringify(name)} does not`, !staysInside(name));
}

const files = [
  ["hop/system.lisp", "(load \"hop.lisp\")\n"],
  ["hop/hop.lisp", ";;; Ein Känguru → hüpft 🦘\n(defun hop () 1)\n"],
  ["hop/empty.lisp", ""],
];
const bytes = zip(files, new Date(2026, 11, 25, 13, 30, 42));
const view = new DataView(bytes.buffer);
const text = (from, length) => new TextDecoder().decode(bytes.subarray(from, from + length));

const end = bytes.length - 22;
check("the end record", view.getUint32(end, true) === 0x06054b50);
check("how many files", view.getUint16(end + 10, true) === files.length);
let entry = view.getUint32(end + 16, true);
check("the directory ends at the end record", entry + view.getUint32(end + 12, true) === end);
for (const [name, contents] of files) {
  check(`${name}: a directory entry`, view.getUint32(entry, true) === 0x02014b50);
  const length = view.getUint32(entry + 24, true);
  const nameLength = view.getUint16(entry + 28, true);
  check(`${name}: its name`, text(entry + 46, nameLength) === name);
  const local = view.getUint32(entry + 42, true);
  check(`${name}: its header`, view.getUint32(local, true) === 0x04034b50);
  check(`${name}: its name there`, text(local + 30, nameLength) === name);
  check(`${name}: its text`, text(local + 30 + nameLength, length) === contents);
  check(`${name}: its CRC`,
        view.getUint32(local + 14, true) === crc32(new TextEncoder().encode(contents)));
  entry += 46 + nameLength;
}
check("nothing left in the directory", entry === end);
check("no files at all", zip([]).length === 22);

if (process.argv[2]) writeFileSync(process.argv[2], bytes);
if (failed) process.exit(1);
console.log("an exported system's archive reads back");
