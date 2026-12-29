/* Win32 half of font-probe.m (ask #14503): the DLLs loaded in this process, and
 * Windows' own glyph coverage per font face. Plain C, so windows.h stays away from the
 * Objective-C headers. */
#include <windows.h>
#include <stdio.h>
#include <string.h>
#include <wchar.h>

void probe_modules(void)
{
  const wchar_t *mods[] = { L"gnustep-gui-0.dll", L"gnustep-base-1_31.dll", NULL };
  int m;
  for (m = 0; mods[m] != NULL; m++)
    {
      HMODULE h = GetModuleHandleW(mods[m]);
      wchar_t path[MAX_PATH];
      path[0] = 0;
      if (h != NULL)
        GetModuleFileNameW(h, path, MAX_PATH);
      printf("module %ls %ls\n", mods[m], h != NULL ? (const wchar_t *)path : L"(not-loaded)");
    }
}

void probe_cover(const char **faces, const unsigned short *chars, unsigned n)
{
  HDC dc = CreateCompatibleDC(NULL);
  int f;
  for (f = 0; faces[f] != NULL; f++)
    {
      wchar_t wname[64], face[64];
      HFONT font;
      HGDIOBJ old;
      unsigned c;

      face[0] = 0;
      MultiByteToWideChar(CP_UTF8, 0, faces[f], -1, wname, 64);
      font = CreateFontW(-16, 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, 0, 0, wname);
      old = SelectObject(dc, font);
      GetTextFaceW(dc, 64, face);
      printf("cover %s present=%d", faces[f], _wcsicmp(face, wname) == 0);
      for (c = 0; c < n; c++)
        {
          WCHAR ch = (WCHAR)chars[c];
          WORD gi = 0xFFFF;
          GetGlyphIndicesW(dc, &ch, 1, &gi, GGI_MARK_NONEXISTING_GLYPHS);
          printf(" U+%04X=%d", chars[c], gi != 0xFFFF);
        }
      printf("\n");
      SelectObject(dc, old);
      DeleteObject(font);
    }
  DeleteDC(dc);
}
