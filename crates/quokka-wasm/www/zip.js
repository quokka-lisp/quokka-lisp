// A zip archive of text files, for an exported system (#329): a page saves
// files one at a time, and a browser asks about each one after the first,
// so several files go to the person as one.
//
// Nothing is compressed (method 0, "stored"): the files are source text,
// small, and an archive that stores them is a few records of fixed shape
// around the bytes. The format is PKWARE's APPNOTE.TXT, sections 4.3.7
// (a file's header), 4.3.12 (the directory at the end) and 4.3.16.

// The CRC-32 of zip and PNG: the remainder of the bytes, read as a
// polynomial, divided by 0x104C11DB7, a bit at a time from the low end.
export function crc32(bytes) {
  let crc = 0xffffffff;
  for (const byte of bytes) {
    crc ^= byte;
    for (let bit = 0; bit < 8; bit++) crc = (crc >>> 1) ^ (crc & 1 ? 0xedb88320 : 0);
  }
  return (crc ^ 0xffffffff) >>> 0;
}

// Is NAME a file inside the folder an archive is unpacked in? One that is
// absolute, or goes up with `..`, would be written elsewhere by a careless
// unpacker ("zip slip"), and `\\` and `:` are how Windows writes both.
export function staysInside(name) {
  return !/[\\:\0]/.test(name) &&
    name.split("/").every((part) => part !== "" && part !== "." && part !== "..");
}

// FILES is a list of [name, text]; the names may have folders in them,
// written with `/`. Answers the archive's bytes.
export function zip(files, now = new Date()) {
  const encoder = new TextEncoder();
  // MS-DOS's date and time: two-second steps, years from 1980.
  const time = (now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1);
  const date = ((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate();
  const parts = [];
  const directory = [];
  let offset = 0;
  for (const [name, text] of files) {
    const nameBytes = encoder.encode(name);
    const data = encoder.encode(text);
    // What a file's header and its entry in the directory both say: version
    // 2.0, names in UTF-8 (flag bit 11), stored, when, and how big.
    const common = record(26, [
      [2, 20], [2, 0x0800], [2, 0], [2, time], [2, date],
      [4, crc32(data)], [4, data.length], [4, data.length], [2, nameBytes.length], [2, 0],
    ]);
    const header = [record(4, [[4, 0x04034b50]]), common, nameBytes, data];
    directory.push(record(6, [[4, 0x02014b50], [2, 20]]), common,
                   record(14, [[2, 0], [2, 0], [2, 0], [4, 0], [4, offset]]), nameBytes);
    parts.push(...header);
    offset += size(header);
  }
  const end = record(22, [
    [4, 0x06054b50], [2, 0], [2, 0], [2, files.length], [2, files.length],
    [4, size(directory)], [4, offset], [2, 0],
  ]);
  return joined([...parts, ...directory, end]);
}

// LENGTH bytes holding FIELDS, each [bytes, value], lowest byte first.
function record(length, fields) {
  const bytes = new Uint8Array(length);
  const view = new DataView(bytes.buffer);
  let at = 0;
  for (const [width, value] of fields) {
    if (width === 2) view.setUint16(at, value, true);
    else view.setUint32(at, value, true);
    at += width;
  }
  return bytes;
}

const size = (chunks) => chunks.reduce((sum, chunk) => sum + chunk.length, 0);

function joined(chunks) {
  const all = new Uint8Array(size(chunks));
  let at = 0;
  for (const chunk of chunks) { all.set(chunk, at); at += chunk.length; }
  return all;
}
