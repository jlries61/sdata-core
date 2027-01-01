--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with GNAT.Strings;

--  Whole-file text loading shared by the text-format readers (CSV, C5).
private package SData_Core.File_IO.Text_Load is

   --  The whole file as one heap string (a file can be far larger than the
   --  stack); the caller frees it.
   function Read_Whole_File (File_Name : String) return GNAT.Strings.String_Access;

   --  The first Max bytes of the file (fewer if it is shorter), for
   --  sniffing a byte-order mark or NUL bytes without reading it all.
   function Read_Head (File_Name : String; Max : Positive) return String;

   --  Whole file as UTF-8, UTF-8 BOM stripped.  Charset "" / "AUTO": a
   --  UTF-32/16 BOM selects iconv; otherwise a NUL in the first 4096 bytes
   --  raises the same Script_Error text CSV's Detect_And_Load uses; otherwise
   --  the bytes as-is.  A named charset always goes through
   --  SData_Core.Charset.To_UTF8 ("UTF-16" picks the byte order from a BOM,
   --  little-endian without one, as the CSV reader does; any UTF-16* name
   --  refuses a file with no NUL bytes, with the CSV reader's "not valid
   --  UTF-16 text" error).  A file of 2 GiB or more is refused first, with
   --  Script_Error ""<file>": too large for the C5 reader (2 GiB limit)"
   --  (only the C5 reader calls this; CSV reads through its own paths).
   --  Caller frees.
   function Load_UTF8 (File_Name, Charset : String) return GNAT.Strings.String_Access;

end SData_Core.File_IO.Text_Load;
