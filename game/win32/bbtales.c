// bbtales.dll, what bbtales' copy of the original's exe imports in place of SHELL32.dll:
// - My Documents is BBTALES_DOCS, so the player's saves and config are out of its reach;
// - BBTALES_HIDDEN: its windows are on a desktop of their own, never shown;
// - its message boxes go to stderr, nobody is there to close them;
// - t.shot: the page's openURL("bbtales-shot:<name>") saves the last frame to BBTALES_SHOTS\<name>.png.
#include <windows.h>
#include <GL/gl.h>
#include <stdio.h>

#define EXPORT __declspec(dllexport)

static BOOL (WINAPI *swap_buffers)(HDC);
static GLuint last;  // a texture with the last frame
static int width, height;

// gdiplus' flat API, its headers are C++ only
int WINAPI GdiplusStartup(ULONG_PTR *token, const void *input, void *output);
int WINAPI GdipCreateBitmapFromScan0(INT w, INT h, INT stride, INT format, BYTE *scan0, void **bitmap);
int WINAPI GdipSaveImageToFile(void *image, const WCHAR *file, const CLSID *encoder, const void *params);
int WINAPI GdipDisposeImage(void *image);

EXPORT HRESULT WINAPI SHGetFolderPathA(HWND wnd, int folder, HANDLE token, DWORD flags, LPSTR path)
{
	DWORD n = GetEnvironmentVariableA("BBTALES_DOCS", path, MAX_PATH);
	if (!n || n >= MAX_PATH) ExitProcess(3);  // never the player's own
	return S_OK;
}

static BOOL WINAPI swap_buffers_kept(HDC dc)
{
	RECT r;
	GLint bound;
	if (GetClientRect(WindowFromDC(dc), &r) && r.right > 0 && r.bottom > 0) {
		glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
		if (!last) glGenTextures(1, &last);
		glBindTexture(GL_TEXTURE_2D, last);
		if (r.right != width || r.bottom != height) {
			width = r.right, height = r.bottom;
			glCopyTexImage2D(GL_TEXTURE_2D, 0, GL_RGB, 0, 0, width, height, 0);
		} else
			glCopyTexSubImage2D(GL_TEXTURE_2D, 0, 0, 0, 0, 0, width, height);
		glBindTexture(GL_TEXTURE_2D, bound);
	}
	return swap_buffers(dc);
}

static void shot(const char *name)
{
	static const CLSID png = {0x557cf406, 0x1a04, 0x11d3, {0x9a, 0x73, 0x00, 0x00, 0xf8, 0x1e, 0xf3, 0x2e}};
	struct { UINT32 version; void *callback; BOOL no_thread, no_codecs; } input = {1};
	static ULONG_PTR token;
	WCHAR path[1024], part[1024];
	void *image;
	GLint bound;
	int stride = (width * 3 + 3) & ~3, n = GetEnvironmentVariableW(L"BBTALES_SHOTS", path, 512);
	BYTE *pixels;
	if (!last || !n || n >= 512) return;
	path[n++] = '\\';
	if (!MultiByteToWideChar(CP_UTF8, 0, name, -1, path + n, 500)) return;
	wcscat(wcscpy(part, path), L".part");
	wcscat(path, L".png");
	if (!(pixels = malloc(stride * height))) return;

	glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
	glPushClientAttrib(GL_CLIENT_PIXEL_STORE_BIT);
	glPixelStorei(GL_PACK_ALIGNMENT, 4);
	glPixelStorei(GL_PACK_ROW_LENGTH, 0);
	glBindTexture(GL_TEXTURE_2D, last);
	glGetTexImage(GL_TEXTURE_2D, 0, GL_BGR_EXT, GL_UNSIGNED_BYTE, pixels);
	glBindTexture(GL_TEXTURE_2D, bound);
	glPopClientAttrib();

	if (!token) GdiplusStartup(&token, &input, NULL);
	// 24bppRGB; GL's rows go from the bottom up
	if (!GdipCreateBitmapFromScan0(width, height, -stride, 0x21808, pixels + stride * (height - 1), &image)) {
		if (!GdipSaveImageToFile(image, part, &png, NULL)) MoveFileExW(part, path, MOVEFILE_REPLACE_EXISTING);
		GdipDisposeImage(image);
	}
	free(pixels);
}

EXPORT HINSTANCE WINAPI ShellExecuteA(HWND wnd, LPCSTR op, LPCSTR file, LPCSTR args, LPCSTR dir, INT show)
{
	if (file && !strncmp(file, "bbtales-shot:", 13)) shot(file + 13);
	return (HINSTANCE)33;  // links to web pages aren't opened
}

static int WINAPI message_box(HWND wnd, LPCSTR text, LPCSTR caption, UINT type)
{
	fprintf(stderr, "message box: %s: %s\n", caption, text);
	fflush(stderr);
	return IDOK;
}

// Puts `with` in place of the exe's import of dll's function `name`.
static void *import(const char *dll, const char *name, void *with)
{
	BYTE *base = (BYTE *)GetModuleHandleA(NULL);
	IMAGE_NT_HEADERS *nt = (IMAGE_NT_HEADERS *)(base + ((IMAGE_DOS_HEADER *)base)->e_lfanew);
	IMAGE_DATA_DIRECTORY *imports = &nt->OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IMPORT];
	IMAGE_IMPORT_DESCRIPTOR *d = (void *)(base + imports->VirtualAddress);
	for (; d->Name; d++) {
		if (_stricmp((char *)base + d->Name, dll)) continue;
		IMAGE_THUNK_DATA *names = (void *)(base + d->OriginalFirstThunk), *at = (void *)(base + d->FirstThunk);
		for (; names->u1.AddressOfData; names++, at++) {
			if (IMAGE_SNAP_BY_ORDINAL(names->u1.Ordinal)) continue;
			if (strcmp((char *)((IMAGE_IMPORT_BY_NAME *)(base + names->u1.AddressOfData))->Name, name)) continue;
			void *was = (void *)GetProcAddress(GetModuleHandleA(dll), name);
			DWORD rights;
			VirtualProtect(at, sizeof *at, PAGE_READWRITE, &rights);
			at->u1.Function = (ULONG_PTR)with;
			VirtualProtect(at, sizeof *at, rights, &rights);
			return was;
		}
	}
	fprintf(stderr, "bbtales.dll: the exe doesn't import %s from %s\n", name, dll);
	ExitProcess(3);
}

// A process gets its desktop when it's created: this one runs the game again on one of its own, and waits.
static void run_hidden(void)
{
	STARTUPINFOA si;
	PROCESS_INFORMATION game;
	DWORD code = 3;
	GetStartupInfoA(&si);
	si.lpDesktop = "bbtales";
	SetEnvironmentVariableA("BBTALES_HIDDEN", NULL);
	if (CreateDesktopA(si.lpDesktop, NULL, NULL, 0, GENERIC_ALL, NULL)
			&& CreateProcessA(NULL, GetCommandLineA(), NULL, NULL, TRUE, 0, NULL, NULL, &si, &game)) {
		WaitForSingleObject(game.hProcess, INFINITE);
		GetExitCodeProcess(game.hProcess, &code);
	} else
		fprintf(stderr, "bbtales.dll: can't run on a desktop of its own, error %lu\n", GetLastError());
	TerminateProcess(GetCurrentProcess(), code);
}

BOOL WINAPI DllMain(HINSTANCE dll, DWORD reason, void *reserved)
{
	if (reason != DLL_PROCESS_ATTACH) return TRUE;
	if (GetEnvironmentVariableA("BBTALES_HIDDEN", NULL, 0)) run_hidden();
	import("USER32.dll", "MessageBoxA", message_box);
	swap_buffers = import("GDI32.dll", "SwapBuffers", swap_buffers_kept);
	return TRUE;
}
