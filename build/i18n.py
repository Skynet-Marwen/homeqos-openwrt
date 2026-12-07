#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
#
# LuCI translation helpers for luci-app-homeqos, Python 3 standard library only
# (the Windows PC and the Home Assistant build container have no gettext tools
# and no C compiler).
#
#   i18n.py scan   <app dir> [<ref prefix>]      template (.pot) on stdout
#   i18n.py update <template.pot> <lang.po>      merge the template into a .po, keep translations
#   i18n.py check  <template.pot> <lang.po>      fail if the .po is out of date or incomplete
#   i18n.py blank  <template.pot> <lang> <out.po>  untranslated .po (what a LuCI pull request adds)
#   i18n.py lmo    <lang.po> <out.lmo>           compile like LuCI's po2lmo
#
# "scan" follows LuCI's build/i18n-scan.pl for what this app uses (_() and N_() with
# string literals in .js, "title"/"description" in menu.d and acl.d JSON). Before a pull
# request to openwrt/luci, regenerate the template with the real tool in a luci checkout:
#   ./build/i18n-scan.pl applications/luci-app-homeqos > applications/luci-app-homeqos/po/templates/homeqos.pot
#
# "lmo" re-implements the LMO format of LuCI's po2lmo (modules/luci-base/src/po2lmo.c,
# Apache-2.0, Jo-Philipp Wich) and its hash (SuperFastHash, Paul Hsieh), hence the
# Apache-2.0 licence of this file. It is a build tool and is not shipped in any package.

import os
import re
import struct
import sys

WIDTH = 79
M32 = 0xFFFFFFFF


# ---------------------------------------------------------------- PO strings

def po_escape(s):
	return s.replace('\\', '\\\\').replace('"', '\\"').replace('\n', '\\n').replace('\t', '\\t')


def collapse(s):
	# i18n-scan.pl whitespace_collapse(), on an escaped string
	s = re.sub(r'\\(.)', lambda m: ' ' if m.group(1) in 'nt' else '\\' + m.group(1), s)
	s = re.sub(r' {2,}', ' ', s)
	return s.strip(' ')


def wrap(keyword, esc):
	# GNU gettext style: one line if it fits in 79 columns, else msgid "" + chunks cut after spaces
	one = '%s "%s"' % (keyword, esc)
	if len(one) <= WIDTH:
		return [one]
	lines, cur = ['%s ""' % keyword], ''
	for word in re.findall(r'[^ ]+ *| +', esc):
		if cur and len(cur) + len(word) + 2 > WIDTH:
			lines.append('"%s"' % cur)
			cur = ''
		cur += word
	if cur:
		lines.append('"%s"' % cur)
	return lines


# ---------------------------------------------------------------- PO files

class Entry:
	def __init__(self):
		self.refs = []
		self.comments = []
		self.ctxt = None
		self.id = None
		self.plural = None
		self.strs = {}

	def key(self):
		return (self.ctxt or '') + '\x04' + self.id

	def lines(self):
		out = list(self.comments)
		out += ['#: %s' % r for r in self.refs]
		if self.ctxt is not None:
			out += wrap('msgctxt', self.ctxt)
		out += wrap('msgid', self.id)
		if self.plural is not None:
			out += wrap('msgid_plural', self.plural)
			for i in sorted(self.strs) or [0, 1]:
				out += wrap('msgstr[%d]' % i, self.strs.get(i, ''))
		else:
			out += wrap('msgstr', self.strs.get(0, ''))
		return out


def parse_po(path):
	# returns (header escaped msgstr, [Entry]); strings stay escaped as in the file
	entries, cur, field = [], Entry(), None

	def flush():
		nonlocal cur
		if cur.id is not None:
			entries.append(cur)
		cur = Entry()

	with open(path, encoding='utf-8') as f:
		for raw in f:
			line = raw.rstrip('\n')
			if not line.strip():
				continue
			if line.startswith('#'):
				if field is not None and field != 'comment':
					flush()
				field = 'comment'
				if line.startswith('#: '):
					cur.refs += line[3:].split()
				elif not line.startswith('#,'):
					cur.comments.append(line)
				continue
			m = re.match(r'^(msgctxt|msgid_plural|msgid|msgstr(?:\[(\d+)\])?) "(.*)"$', line)
			if m:
				kw = m.group(1)
				if kw in ('msgctxt', 'msgid') and field not in (None, 'comment') and \
						not (kw == 'msgid' and field == 'msgctxt'):
					flush()
				if kw == 'msgctxt':
					cur.ctxt, field = m.group(3), 'msgctxt'
				elif kw == 'msgid':
					cur.id, field = m.group(3), 'msgid'
				elif kw == 'msgid_plural':
					cur.plural, field = m.group(3), 'msgid_plural'
				else:
					n = int(m.group(2) or 0)
					cur.strs[n], field = m.group(3), ('msgstr', n)
				continue
			m = re.match(r'^"(.*)"$', line)
			if m and field is not None:
				if field == 'msgctxt':
					cur.ctxt += m.group(1)
				elif field == 'msgid':
					cur.id += m.group(1)
				elif field == 'msgid_plural':
					cur.plural += m.group(1)
				elif isinstance(field, tuple):
					cur.strs[field[1]] += m.group(1)
				continue
			raise SystemExit('%s: unreadable line: %s' % (path, line))
	flush()
	header = ''
	if entries and entries[0].id == '' and entries[0].ctxt is None:
		header = entries.pop(0).strs.get(0, '')
	return header, entries


def write_po(path, header, entries, header_one_line=False):
	out = ['msgid ""']
	if header_one_line:
		out.append('msgstr "%s"' % header)
	else:
		out.append('msgstr ""')
		for part in re.findall(r'.*?\\n|.+$', header):
			out.append('"%s"' % part)
	for e in entries:
		out.append('')
		out += e.lines()
	data = '\n'.join(out) + '\n'
	if path == '-':
		sys.stdout.write(data)
	else:
		with open(path, 'w', encoding='utf-8', newline='\n') as f:
			f.write(data)


# ---------------------------------------------------------------- scan

JS_STR = r'''(?:'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")'''


def js_unquote(lit):
	body = lit[1:-1]
	esc = {'n': '\n', 't': '\t', 'r': '\r', '0': '\0', 'b': '\b', 'f': '\f', 'v': '\v'}

	def sub(m):
		c = m.group(1)
		if c[0] == 'u':
			return chr(int(c[1:], 16))
		if c[0] == 'x':
			return chr(int(c[1:], 16))
		return esc.get(c, c)
	return re.sub(r'\\(u[0-9a-fA-F]{4}|x[0-9a-fA-F]{2}|.)', sub, body)


def skip_ws(src, i):
	while i < len(src):
		if src[i].isspace():
			i += 1
		elif src.startswith('//', i):
			i = src.find('\n', i)
			i = len(src) if i < 0 else i
		elif src.startswith('/*', i):
			i = src.find('*/', i) + 2
		else:
			break
	return i


def read_literal(src, i):
	# string literal, possibly 'a' + 'b'; returns (text, pos of first literal, end) or None
	i = skip_ws(src, i)
	m = re.compile(JS_STR).match(src, i)
	if not m:
		return None
	start, text, i = m.start(), js_unquote(m.group(0)), m.end()
	while True:
		j = skip_ws(src, i)
		if j < len(src) and src[j] == '+':
			m = re.compile(JS_STR).match(src, skip_ws(src, j + 1))
			if m:
				text += js_unquote(m.group(0))
				i = m.end()
				continue
		return text, start, i


def skip_arg(src, i):
	# skip one call argument (any expression) up to the top-level comma
	depth = 0
	while i < len(src):
		c = src[i]
		if c in '([{':
			depth += 1
		elif c in ')]}':
			if depth == 0:
				return None
			depth -= 1
		elif c == ',' and depth == 0:
			return i + 1
		elif c in '\'"':
			m = re.compile(JS_STR).match(src, i)
			if m:
				i = m.end()
				continue
		i += 1
	return None


def scan_js(src):
	found = []
	for m in re.finditer(r'(?<![\w$.])(N_|_)\s*\(', src):
		i = m.end()
		if m.group(1) == 'N_':
			i = skip_arg(src, i)
			if i is None:
				continue
		one = read_literal(src, i)
		if not one:
			continue
		text, pos, i = one
		plural = ctxt = None
		if m.group(1) == 'N_':
			i = skip_ws(src, i)
			if i >= len(src) or src[i] != ',':
				continue
			two = read_literal(src, i + 1)
			if not two:
				continue
			plural, _, i = two
		i = skip_ws(src, i)
		if i < len(src) and src[i] == ',':
			c = read_literal(src, i + 1)
			if c:
				ctxt = c[0]
		found.append((src.count('\n', 0, pos) + 1, ctxt, text, plural))
	return found


def scan_json(src):
	found = []
	for m in re.finditer(r'"(?:title|description)"\s*:\s*("(?:[^"\\]|\\.)*")', src):
		text = js_unquote(m.group(1))
		found.append((src.count('\n', 0, m.start(1)) + 1, None, text, None))
	return found


def cmd_scan(appdir, prefix=None):
	appdir = appdir.rstrip('/\\')
	prefix = prefix or 'applications/' + os.path.basename(os.path.abspath(appdir))
	msgs = {}
	for root, dirs, files in os.walk(appdir):
		dirs.sort()
		for name in sorted(files):
			path = os.path.join(root, name)
			rel = os.path.relpath(path, appdir).replace(os.sep, '/')
			if name.endswith('.js'):
				scanner = scan_js
			elif name.endswith('.json') and ('/menu.d/' in '/' + rel or '/acl.d/' in '/' + rel):
				scanner = scan_json
			else:
				continue
			with open(path, encoding='utf-8') as f:
				src = f.read()
			for line, ctxt, text, plural in scanner(src):
				msgid = collapse(po_escape(text))
				if not msgid:
					continue
				e = msgs.get((ctxt, msgid))
				if not e:
					e = msgs[(ctxt, msgid)] = Entry()
					e.ctxt = None if ctxt is None else collapse(po_escape(ctxt))
					e.id = msgid
				if plural is not None:
					e.plural = collapse(po_escape(plural))
					e.strs = {0: '', 1: ''}
				ref = '%s/%s:%d' % (prefix, rel, line)
				if ref not in e.refs:
					e.refs.append(ref)
	entries = sorted(msgs.values(), key=lambda e: (e.id.encode('utf-8'), (e.ctxt or '').encode('utf-8')))
	for e in entries:
		e.refs.sort(key=lambda r: (r.rsplit(':', 1)[0], int(r.rsplit(':', 1)[1])))
	return entries


# ---------------------------------------------------------------- update / check / blank

def merge(pot, po):
	_, tmpl = parse_po(pot)
	header, old = parse_po(po) if os.path.exists(po) else ('', [])
	known = {e.key(): e for e in old}
	merged, missing = [], []
	for t in tmpl:
		e = Entry()
		e.refs, e.ctxt, e.id, e.plural = list(t.refs), t.ctxt, t.id, t.plural
		o = known.pop(t.key(), None)
		if o:
			e.comments = [c for c in o.comments if not c.startswith('#~')]
			e.strs = dict(o.strs)
		if e.plural is not None:
			for i in (0, 1):
				e.strs.setdefault(i, '')
		if not any(e.strs.values()) or (e.plural is not None and not all(e.strs.values())):
			missing.append(e.id)
		merged.append(e)
	return header, merged, missing, list(known)


def cmd_update(pot, po):
	header, merged, missing, obsolete = merge(pot, po)
	write_po(po, header, merged)
	for m in missing:
		print('untranslated: %s' % m, file=sys.stderr)
	for o in obsolete:
		print('dropped (no longer in the template): %s' % o.split('\x04', 1)[1], file=sys.stderr)


def cmd_check(pot, po):
	header, merged, missing, obsolete = merge(pot, po)
	_, cur = parse_po(po)
	cur = {e.key(): e for e in cur}
	stale = [e.id for e in merged if e.key() in cur and cur[e.key()].refs != e.refs]
	for m in missing:
		print('untranslated: %s' % m)
	for o in obsolete:
		print('obsolete: %s' % o.split('\x04', 1)[1])
	for s in stale:
		print('stale references: %s' % s)
	if missing or obsolete or stale:
		raise SystemExit('%s: run "i18n.py update %s %s"' % (po, pot, po))
	print('ok  %s (%d strings)' % (po, len(merged)))


PLURALS = {'fr': 'nplurals=2; plural=n > 1;'}


def cmd_blank(pot, lang, out):
	_, tmpl = parse_po(pot)
	for e in tmpl:
		e.strs = {0: '', 1: ''} if e.plural is not None else {0: ''}
	header = 'Content-Type: text/plain; charset=UTF-8\\nLanguage: %s\\n' % lang
	if lang in PLURALS:
		header += 'Plural-Forms: %s\\n' % PLURALS[lang]
	write_po(out, header, tmpl)


# ---------------------------------------------------------------- lmo (po2lmo)

def sfh(data):
	n = len(data)
	if n == 0:
		return 0

	def s8(b):
		return b - 256 if b >= 128 else b
	h, i = n, 0
	for _ in range(n >> 2):
		h = (h + (data[i] | data[i + 1] << 8)) & M32
		tmp = (((data[i + 2] | data[i + 3] << 8) << 11) ^ h) & M32
		h = ((h << 16) ^ tmp) & M32
		h = (h + (h >> 11)) & M32
		i += 4
	rem = n & 3
	if rem == 3:
		h = (h + (data[i] | data[i + 1] << 8)) & M32
		h ^= (h << 16) & M32
		h ^= (s8(data[i + 2]) << 18) & M32
		h = (h + (h >> 11)) & M32
	elif rem == 2:
		h = (h + (data[i] | data[i + 1] << 8)) & M32
		h ^= (h << 11) & M32
		h = (h + (h >> 17)) & M32
	elif rem == 1:
		h = (h + s8(data[i])) & M32
		h ^= (h << 10) & M32
		h = (h + (h >> 1)) & M32
	h ^= (h << 3) & M32
	h = (h + (h >> 5)) & M32
	h ^= (h << 4) & M32
	h = (h + (h >> 17)) & M32
	h ^= (h << 25) & M32
	h = (h + (h >> 6)) & M32
	return h


def po2lmo_unescape(s):
	# po2lmo's extract_string() only resolves \" and \\ (\n stays a backslash and an n)
	return re.sub(r'\\(["\\])', r'\1', s).encode('utf-8')


def cmd_lmo(po, out):
	header, entries = parse_po(po)
	data, index = bytearray(), []

	def put(b):
		data.extend(b)
		data.extend(b'\0' * ((4 - len(b) % 4) % 4))

	for field in header.split('\\n'):
		if field.lower().startswith('plural-forms: '):
			v = po2lmo_unescape(field[14:])
			index.append((0, 0, len(data), len(v)))
			put(v)
			break
	for e in entries:
		if not e.strs.get(0):
			continue
		nforms = max(e.strs) + 1 if e.plural is not None else 1
		mid, ctx = po2lmo_unescape(e.id), None if e.ctxt is None else po2lmo_unescape(e.ctxt)
		for i in range(nforms):
			val = e.strs.get(i)
			if not val:
				continue
			key = mid
			if ctx is not None:
				key = ctx + b'\1' + mid
			if e.plural is not None:
				key += b'\2' + str(i).encode()
			v = po2lmo_unescape(val)
			kid = sfh(key)
			if kid == sfh(v):
				continue
			index.append((kid, nforms, len(data), len(v)))
			put(v)
	if not data:
		raise SystemExit('%s: nothing to compile' % po)
	offset = len(data)
	for kid, vid, off, ln in sorted(index, key=lambda x: x[0]):
		data += struct.pack('>IIII', kid, vid, off, ln)
	data += struct.pack('>I', offset)
	with open(out, 'wb') as f:
		f.write(data)
	print('%s: %d strings' % (out, len(index)))


def main(argv):
	cmds = {
		'scan': (cmd_scan, (1, 2)),
		'update': (cmd_update, (2, 2)),
		'check': (cmd_check, (2, 2)),
		'blank': (cmd_blank, (3, 3)),
		'lmo': (cmd_lmo, (2, 2)),
	}
	if len(argv) < 2 or argv[1] not in cmds or not cmds[argv[1]][1][0] <= len(argv) - 2 <= cmds[argv[1]][1][1]:
		raise SystemExit(__doc__ if __doc__ else open(__file__, encoding='utf-8').read().split('\n\n')[0])
	fn = cmds[argv[1]][0]
	if argv[1] == 'scan':
		write_po('-', 'Content-Type: text/plain; charset=UTF-8', fn(*argv[2:]), header_one_line=True)
	else:
		fn(*argv[2:])


if __name__ == '__main__':
	if hasattr(sys.stdout, 'reconfigure'):
		sys.stdout.reconfigure(encoding='utf-8', newline='\n')
	main(sys.argv)
