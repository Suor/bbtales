// Squirrel's `sq` shell with the game's file system: when the cwd has `vfs.layers`, `loadfile` serves
// the scripts of its layers (the game's .dat, mod zips and dirs) merged as the game picks them, and
// ::__CT_FILES lists them for IO.enumerateFiles. Other paths load from disk as before.
// Built on sq30's 3.0, the game's .cnut loads as it is; on the engine's 3.2 fork, transcoded as the engine does.
//   vfs.layers, tab-separated lines in mount order:
//     dat <archive>            its .cnut only
//     zip <archive>
//     dir <root> <sub>...      files under each <root>/<sub>, named relative to <root>
//     nut <root> <prefix> <archive>...  decompiled scripts standing in for <prefix>/x.cnut, at the archives' times
//     name <entry>             an extra __CT_FILES entry
#include <squirrel.h>
#include <sqstdio.h>
#include <sqstdaux.h>
#include <dirent.h>
#include <sys/stat.h>
#include <time.h>
#include <string>
#include <vector>
#include <map>
#include <set>
#include <algorithm>
#include "miniz.h"
#if SQUIRREL_VERSION_NUMBER >= 320
extern "C" int sqbb_transcode(const unsigned char *src, size_t len, unsigned char **out, size_t *out_len);
extern "C" void sqbb_free(unsigned char *p, size_t len);
#endif

static void sqbb_mount(HSQUIRRELVM v);
// sq.c's main, the layers mounted once its libs are registered.
#define sqstd_seterrorhandlers(v) (sqstd_seterrorhandlers(v), sqbb_mount(v))
#include "sq.c"
#undef sqstd_seterrorhandlers

// A time that can't be read is unknown (`known` false); `fix`: a decompiled script, patched as it's read.
struct Entry { int zip; mz_uint index; std::string path; long long time; bool known, fix; };

static std::vector<mz_zip_archive *> zips;
static std::map<std::string, Entry> picked;

static std::vector<std::string> fields(const std::string &line)
{
	std::vector<std::string> out;
	size_t i = 0, j;
	while ((j = line.find('\t', i)) != std::string::npos) { out.push_back(line.substr(i, j - i)); i = j + 1; }
	out.push_back(line.substr(i));
	return out;
}

static bool ends(const std::string &s, const char *suffix)
{
	size_t n = strlen(suffix);
	return s.size() >= n && s.compare(s.size() - n, n, suffix) == 0;
}

static void mount_zip(std::map<std::string, Entry> &files, const std::string &path, bool cnutOnly)
{
	mz_zip_archive *z = (mz_zip_archive *)calloc(1, sizeof(mz_zip_archive));
	if (!mz_zip_reader_init_file(z, path.c_str(), 0)) { fprintf(stderr, "sqbb: can't read %s\n", path.c_str()); exit(2); }
	zips.push_back(z);
	for (mz_uint i = 0, n = mz_zip_reader_get_num_files(z); i < n; i++) {
		mz_zip_archive_file_stat st;
		mz_zip_reader_file_stat(z, i, &st);
		std::string rel = st.m_filename;
		// Some mods are zipped on Windows with `\` separators.
		for (size_t k = 0; k < rel.size(); k++) if (rel[k] == '\\') rel[k] = '/';
		if (rel.empty() || rel[rel.size() - 1] == '/' || cnutOnly && !ends(rel, ".cnut")) continue;
		Entry e = {(int)zips.size() - 1, i, "", (long long)st.m_time, true, false};
		files[rel] = e;
	}
}

static void mount_dir(std::map<std::string, Entry> &files, const std::string &root, const std::string &rel)
{
	std::string dir = rel.empty() ? root : root + "/" + rel;
	DIR *d = opendir(dir.c_str());
	if (!d) return;
	while (struct dirent *de = readdir(d)) {
		std::string name = de->d_name;
		if (name == "." || name == "..") continue;
		std::string r = rel.empty() ? name : rel + "/" + name, p = dir + "/" + name;
		struct stat st, lst;
		if (stat(p.c_str(), &st) != 0) continue;
		if (S_ISDIR(st.st_mode)) {
			// As pathlib's rglob: symlinked dirs aren't walked.
			if (lstat(p.c_str(), &lst) == 0 && !S_ISLNK(lst.st_mode)) mount_dir(files, root, r);
		} else if (S_ISREG(st.st_mode)) {
			// The local time read as UTC, as codetest.file_time and a zip's DOS time.
			time_t t = st.st_mtime;
			struct tm tm;
			localtime_r(&t, &tm);
			Entry e = {-1, 0, p, (long long)timegm(&tm), true, false};
			files[r] = e;
		}
	}
	closedir(d);
}

static void mount_nut(std::map<std::string, Entry> &files, const std::vector<std::string> &fs)
{
	std::map<std::string, Entry> times, found;
	for (size_t i = 3; i < fs.size(); i++) mount_zip(times, fs[i], true);
	mount_dir(found, fs[1], "");
	for (std::map<std::string, Entry>::iterator it = found.begin(); it != found.end(); ++it) {
		if (!ends(it->first, ".nut")) continue;
		std::string rel = fs[2] + "/" + it->first.substr(0, it->first.size() - 4) + ".cnut";
		std::map<std::string, Entry>::iterator t = times.find(rel);
		Entry e = {-1, 0, it->second.path, t != times.end() ? t->second.time : 0, t != times.end(), true};
		files[rel] = e;
	}
}

static bool read_entry(const Entry &e, std::string &out)
{
	if (e.zip >= 0) {
		size_t size;
		void *p = mz_zip_reader_extract_to_heap(zips[e.zip], e.index, &size, 0);
		if (!p) return false;
		out.assign((const char *)p, size);
		mz_free(p);
		return true;
	}
	FILE *f = fopen(e.path.c_str(), "rb");
	if (!f) return false;
	char buf[65536];
	size_t n;
	out.clear();
	while ((n = fread(buf, 1, sizeof(buf), f)) > 0) out.append(buf, n);
	fclose(f);
	// The decompiler left `$[stack offset 0]` where a function's `this` is read.
	static const std::string damage = "$[stack offset 0]";
	if (e.fix)
		for (size_t i; (i = out.find(damage)) != std::string::npos;) out.replace(i, damage.size(), "this");
	return true;
}

struct Reader { const std::string *s; size_t pos; };

static SQInteger lexfeed(SQUserPointer up)
{
	Reader *r = (Reader *)up;
	// sqstdio's plain feed: a signed char.
	return r->pos < r->s->size() ? (SQInteger)(char)(*r->s)[r->pos++] : 0;
}

// Battle Brothers' .cnut: every write of 8+ bytes is XXTEA-encrypted, so each read is decrypted alike.
static void bb_decrypt(unsigned int *v, unsigned int n)
{
	static const unsigned int key[4] = {238473842u, 20047425u, 14005u, 978629342u};
	unsigned int y, z, sum, p, e;
	if (n < 2) return;
	sum = (6 + 52 / n) * 0x9e3779b9u;
	y = v[0];
	while (sum) {
		e = (sum >> 2) & 3;
		for (p = n - 1; p > 0; p--) {
			z = v[p - 1];
			y = v[p] -= (((z >> 5) ^ (y << 2)) + ((y >> 3) ^ (z << 4))) ^ ((sum ^ y) + (key[(p & 3) ^ e] ^ z));
		}
		z = v[n - 1];
		y = v[0] -= (((z >> 5) ^ (y << 2)) + ((y >> 3) ^ (z << 4))) ^ ((sum ^ y) + (key[(p & 3) ^ e] ^ z));
		sum -= 0x9e3779b9u;
	}
}

static SQInteger cnut_read(SQUserPointer up, SQUserPointer buf, SQInteger size)
{
	Reader *r = (Reader *)up;
	size_t n = r->s->size() - r->pos;
	if (n == 0) return -1;
	if (n > (size_t)size) n = size;
	memcpy(buf, r->s->data() + r->pos, n);
	r->pos += n;
	if ((SQInteger)n == size) bb_decrypt((unsigned int *)buf, size / 4);
	return n;
}

static SQInteger plain_read(SQUserPointer up, SQUserPointer buf, SQInteger size)
{
	Reader *r = (Reader *)up;
	size_t n = std::min(r->s->size() - r->pos, (size_t)size);
	memcpy(buf, r->s->data() + r->pos, n);
	r->pos += n;
	return n ? (SQInteger)n : -1;
}

// sqstd_loadfile over a vfs entry: bytecode by its tag, a UTF-8 BOM skipped.
static SQRESULT load_entry(HSQUIRRELVM v, const Entry &e, const SQChar *name, SQBool printerror)
{
	std::string data;
	if (!read_entry(e, data)) return sq_throwerror(v, _SC("cannot open the file"));
	Reader r = {&data, 0};
	unsigned char *b = (unsigned char *)data.data();
	if (data.size() >= 2 && (b[0] | b[1] << 8) == SQ_BYTECODE_STREAM_TAG) {
#if SQUIRREL_VERSION_NUMBER >= 320
		unsigned char *out;
		size_t n;
		int rc = sqbb_transcode(b, data.size(), &out, &n);
		std::string bytes((const char *)out, n);
		sqbb_free(out, n);
		if (rc) return sq_throwerror(v, (std::string(name) + ": " + bytes).c_str());
		Reader t = {&bytes, 0};
		return sq_readclosure(v, plain_read, &t);
#else
		return sq_readclosure(v, cnut_read, &r);
#endif
	}
	if (data.size() >= 2 && b[0] == 0xEF && b[1] == 0xBB) {
		if (data.size() < 3) return sq_throwerror(v, _SC("io error"));
		if (b[2] != 0xBF) return sq_throwerror(v, _SC("Unrecognozed ecoding"));
		r.pos = 3;
	}
	return sq_compile(v, lexfeed, &r, name, printerror);
}

static SQInteger vfs_loadfile(HSQUIRRELVM v)
{
	const SQChar *filename;
	SQBool printerror = SQFalse;
	sq_getstring(v, 2, &filename);
	if (sq_gettop(v) >= 3) sq_getbool(v, 3, &printerror);
	std::map<std::string, Entry>::iterator it = picked.find(filename);
	SQRESULT res = it != picked.end() ? load_entry(v, it->second, filename, printerror)
		: sqstd_loadfile(v, filename, printerror);
	return SQ_SUCCEEDED(res) ? 1 : SQ_ERROR;
}

static bool newer(const Entry &nut, const Entry &cnut)
{
	return (nut.known ? nut.time : -1) > (cnut.known ? cnut.time : -1);
}

static void sqbb_mount(HSQUIRRELVM v)
{
	FILE *f = fopen("vfs.layers", "r");
	if (!f) return;
	std::map<std::string, Entry> files;
	std::vector<std::string> extra;
	char buf[8192];
	while (fgets(buf, sizeof(buf), f)) {
		std::string line = buf;
		while (!line.empty() && (line[line.size() - 1] == '\n' || line[line.size() - 1] == '\r')) line.erase(line.size() - 1);
		std::vector<std::string> fs = fields(line);
		if (fs[0] == "dat" || fs[0] == "zip") mount_zip(files, fs[1], fs[0] == "dat");
		else if (fs[0] == "dir") for (size_t i = 2; i < fs.size(); i++) mount_dir(files, fs[1], fs[i] == "." ? "" : fs[i]);
		else if (fs[0] == "nut") mount_nut(files, fs);
		else if (fs[0] == "name") extra.push_back(fs[1]);
	}
	fclose(f);

	// Of a script's .nut and .cnut the newer one, a tie or an unknown time loading the .cnut, as the game
	// (the engine's source_is_newer); served as .nut.
	std::set<std::string> stems;
	for (std::map<std::string, Entry>::iterator it = files.begin(); it != files.end(); ++it) {
		const std::string &rel = it->first;
		std::string key = rel;
		if (ends(rel, ".cnut")) {
			std::map<std::string, Entry>::iterator nut = files.find(rel.substr(0, rel.size() - 5) + ".nut");
			if (nut != files.end() && newer(nut->second, it->second)) continue;
			key = rel.substr(0, rel.size() - 5) + ".nut";
		} else if (ends(rel, ".nut")) {
			std::map<std::string, Entry>::iterator cnut = files.find(rel.substr(0, rel.size() - 4) + ".cnut");
			if (cnut != files.end() && !newer(it->second, cnut->second)) continue;
		}
		picked[key] = it->second;
		size_t dot = key.rfind('.');
		stems.insert(dot == std::string::npos ? key : key.substr(0, dot));
	}

	sq_pushroottable(v);
	sq_pushstring(v, _SC("loadfile"), -1);
	sq_newclosure(v, vfs_loadfile, 0);
	sq_setparamscheck(v, -2, _SC(".sb"));
	sq_setnativeclosurename(v, -1, _SC("loadfile"));
	sq_newslot(v, -3, SQFalse);
	sq_pushstring(v, _SC("__CT_FILES"), -1);
	sq_newarray(v, 0);
	for (std::set<std::string>::iterator it = stems.begin(); it != stems.end(); ++it) {
		sq_pushstring(v, it->c_str(), it->size());
		sq_arrayappend(v, -2);
	}
	for (size_t i = 0; i < extra.size(); i++) {
		sq_pushstring(v, extra[i].c_str(), extra[i].size());
		sq_arrayappend(v, -2);
	}
	sq_newslot(v, -3, SQFalse);
	sq_pop(v, 1);
}
