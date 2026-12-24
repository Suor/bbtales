// sqdump FILE...: each file compiled by the game's Squirrel 3.0, as one JSON line: its compile error, or its
// functions' bytecode (lint.py reads it).
#include <stdio.h>
#include <stdlib.h>
#include <string>
#include <squirrel.h>
#include "sqpcheader.h"
#include "sqvm.h"
#include "sqstring.h"
#include "sqtable.h"
#include "sqarray.h"
#include "sqfuncproto.h"
#include "sqclosure.h"

static std::string err;

static void json_str(std::string &out, const SQChar *s, SQInteger n)
{
	out += '"';
	for (SQInteger i = 0; i < n; i++) {
		unsigned char c = s[i];
		if (c == '"' || c == '\\') { out += '\\'; out += c; }
		else if (c < 0x20) { char b[8]; snprintf(b, sizeof(b), "\\u%04x", c); out += b; }
		else out += c;
	}
	out += '"';
}

static void json_obj_str(std::string &out, const SQObjectPtr &o)
{
	if (type(o) == OT_STRING) json_str(out, _stringval(o), _string(o)->_len);
	else out += "null";
}

static void on_compile_error(HSQUIRRELVM, const SQChar *desc, const SQChar *, SQInteger line, SQInteger column)
{
	char b[64];
	snprintf(b, sizeof(b), ",\"line\":%d,\"col\":%d}", (int)line, (int)column);
	err = "{\"error\":";
	json_str(err, desc, (SQInteger)strlen(desc));
	err += b;
}

static void dump(std::string &out, SQFunctionProto *f)
{
	char b[96];
	out += "{\"name\":";
	json_obj_str(out, f->_name);
	out += f->_bgenerator ? ",\"generator\":true" : ",\"generator\":false";
	// Parameters a call must give, `this` among them; variadic ones take any number more
	snprintf(b, sizeof(b), ",\"required\":%d,\"varargs\":%s",
		(int)(f->_nparameters - f->_ndefaultparams), f->_varparams ? "true" : "false");
	out += b;
	out += ",\"lits\":[";
	for (SQInteger i = 0; i < f->_nliterals; i++) { if (i) out += ','; json_obj_str(out, f->_literals[i]); }
	out += "],\"locals\":[";
	for (SQInteger i = 0; i < f->_nlocalvarinfos; i++) {
		SQLocalVarInfo &l = f->_localvarinfos[i];
		if (i) out += ',';
		out += '[';
		json_obj_str(out, l._name);
		snprintf(b, sizeof(b), ",%d,%d,%d]", (int)l._pos, (int)l._start_op, (int)l._end_op);
		out += b;
	}
	out += "],\"outers\":[";
	for (SQInteger i = 0; i < f->_noutervalues; i++) {
		SQOuterVar &o = f->_outervalues[i];
		if (i) out += ',';
		out += '[';
		json_obj_str(out, o._name);
		snprintf(b, sizeof(b), ",%d,%d]", (int)o._type, type(o._src) == OT_INTEGER ? (int)_integer(o._src) : -1);
		out += b;
	}
	out += "],\"lines\":[";
	for (SQInteger i = 0; i < f->_nlineinfos; i++) {
		snprintf(b, sizeof(b), "%s[%d,%d]", i ? "," : "", (int)f->_lineinfos[i]._op, (int)f->_lineinfos[i]._line);
		out += b;
	}
	out += "],\"ins\":[";
	for (SQInteger i = 0; i < f->_ninstructions; i++) {
		SQInstruction &n = f->_instructions[i];
		snprintf(b, sizeof(b), "%s[%d,%d,%d,%d,%d]", i ? "," : "", n.op, n._arg0, (int)n._arg1, n._arg2, n._arg3);
		out += b;
	}
	out += "],\"funcs\":[";
	for (SQInteger i = 0; i < f->_nfunctions; i++) {
		if (i) out += ',';
		dump(out, _funcproto(f->_functions[i]));
	}
	out += "]}";
}

int main(int argc, char **argv)
{
	HSQUIRRELVM v = sq_open(1024);
	sq_setcompilererrorhandler(v, on_compile_error);
	for (int i = 1; i < argc; i++) {
		FILE *fp = fopen(argv[i], "rb");
		std::string src, out = "{\"file\":";
		json_str(out, argv[i], (SQInteger)strlen(argv[i]));
		if (!fp) { printf("%s,\"error\":\"can't read\"}\n", out.c_str()); continue; }
		char buf[65536];
		size_t n;
		while ((n = fread(buf, 1, sizeof(buf), fp)) > 0) src.append(buf, n);
		fclose(fp);
		err.clear();
		if (SQ_FAILED(sq_compilebuffer(v, src.c_str(), (SQInteger)src.size(), argv[i], SQTrue))) {
			out += ",\"compile\":" + (err.empty() ? std::string("{\"error\":\"?\"}") : err);
		} else {
			HSQOBJECT clo;
			sq_getstackobj(v, -1, &clo);
			out += ",\"fn\":";
			dump(out, _closure(clo)->_function);
			sq_pop(v, 1);
		}
		puts((out + "}").c_str());
	}
	sq_close(v);
	return 0;
}
