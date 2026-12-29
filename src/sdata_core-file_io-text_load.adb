--  Copyright (C) 2026 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Streams;
with Ada.Strings.Fixed;
with Ada.Strings.UTF_Encoding;
with SData_Core.Charset;

package body SData_Core.File_IO.Text_Load is

   --  The whole file as one heap string (a file can be far larger than the
   --  stack); the caller frees it.
   function Read_Whole_File (File_Name : String) return GNAT.Strings.String_Access
   is
      use Ada.Streams;
      F      : Ada.Streams.Stream_IO.File_Type;
      Sz     : constant Natural := Natural (Ada.Directories.Size (File_Name));
      Result : GNAT.Strings.String_Access := new String (1 .. Sz);
      Chunk  : Stream_Element_Array (1 .. 65_536);
      Last   : Stream_Element_Offset;
      Filled : Natural := 0;
   begin
      Ada.Streams.Stream_IO.Open (F, Ada.Streams.Stream_IO.In_File, File_Name);
      while Filled < Sz and then not Ada.Streams.Stream_IO.End_Of_File (F) loop
         Ada.Streams.Stream_IO.Read (F, Chunk, Last);
         for I in 1 .. Natural (Last) loop
            exit when Filled = Sz;
            Filled := Filled + 1;
            Result (Filled) := Character'Val (Chunk (Stream_Element_Offset (I)));
         end loop;
      end loop;
      Ada.Streams.Stream_IO.Close (F);
      if Filled < Sz then
         declare
            Short : constant GNAT.Strings.String_Access :=
               new String'(Result (1 .. Filled));
         begin
            GNAT.Strings.Free (Result);
            return Short;
         end;
      end if;
      return Result;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (F) then
            Ada.Streams.Stream_IO.Close (F);
         end if;
         GNAT.Strings.Free (Result);
         raise;
   end Read_Whole_File;

   --  The first Max bytes of the file (fewer if it is shorter), for
   --  sniffing a byte-order mark or NUL bytes without reading it all.
   function Read_Head (File_Name : String; Max : Positive) return String is
      use Ada.Streams;
      F      : Ada.Streams.Stream_IO.File_Type;
      Detect : Ada.Streams.Stream_Element_Array
                 (1 .. Stream_Element_Offset (Max));
      Last   : Ada.Streams.Stream_Element_Offset;
   begin
      Ada.Streams.Stream_IO.Open
         (F, Ada.Streams.Stream_IO.In_File, File_Name);
      Ada.Streams.Stream_IO.Read (F, Detect, Last);
      Ada.Streams.Stream_IO.Close (F);
      return Head : String (1 .. Natural (Last)) do
         for I in Head'Range loop
            Head (I) := Character'Val (Detect (Stream_Element_Offset (I)));
         end loop;
      end return;
   exception
      when others =>
         if Ada.Streams.Stream_IO.Is_Open (F) then
            Ada.Streams.Stream_IO.Close (F);
         end if;
         raise;
   end Read_Head;

   --  S without a leading UTF-8 byte-order mark, as a new heap string when
   --  one had to be removed.  S is consumed (freed or returned).
   function Strip_BOM_8 (S : GNAT.Strings.String_Access)
      return GNAT.Strings.String_Access
   is
      BOM    : constant String := Ada.Strings.UTF_Encoding.BOM_8;
      Tmp    : GNAT.Strings.String_Access := S;
      Result : GNAT.Strings.String_Access;
   begin
      if S'Length >= BOM'Length
         and then S (S'First .. S'First + BOM'Length - 1) = BOM
      then
         Result := new String'(S (S'First + BOM'Length .. S'Last));
         GNAT.Strings.Free (Tmp);
         return Result;
      end if;
      return S;
   end Strip_BOM_8;

   --  The file converted from Charset to UTF-8 by iconv.
   function Convert (File_Name, Charset : String)
      return GNAT.Strings.String_Access
   is
      Conv : SData_Core.Charset.Converter;
      Raw  : GNAT.Strings.String_Access;
      UTF8 : GNAT.Strings.String_Access;
   begin
      SData_Core.Charset.Open (Conv, Charset);
      Raw := Read_Whole_File (File_Name);
      SData_Core.Charset.To_UTF8 (Conv, Raw.all, """" & File_Name & """", UTF8);
      GNAT.Strings.Free (Raw);
      return Strip_BOM_8 (UTF8);
   exception
      when others =>
         GNAT.Strings.Free (Raw);
         GNAT.Strings.Free (UTF8);
         raise;
   end Convert;

   --  CHARSET="" / AUTO: a byte-order mark picks the encoding; otherwise the
   --  file must be UTF-8 (or ASCII) text, which a NUL byte rules out.
   function Detect_And_Load (File_Name : String)
      return GNAT.Strings.String_Access
   is
      use Ada.Strings.UTF_Encoding;
      Head : constant String := Read_Head (File_Name, 4096);
   begin
      --  The UTF-32LE mark begins with the UTF-16LE one, so test it first.
      if Head'Length >= 4
        and then (Head (1 .. 4) = SData_Core.Charset.BOM_UTF32LE
                  or else Head (1 .. 4) = SData_Core.Charset.BOM_UTF32BE)
      then
         return Convert (File_Name, "UTF-32");
      elsif Head'Length >= 2 and then Head (1 .. 2) = BOM_16LE then
         return Convert (File_Name, "UTF-16LE");
      elsif Head'Length >= 2 and then Head (1 .. 2) = BOM_16BE then
         return Convert (File_Name, "UTF-16BE");
      end if;
      for C of Head loop
         if C = ASCII.NUL then
            raise SData_Core.Script_Error with
               """" & File_Name & """: contains NUL bytes, so it is not "
               & "UTF-8 text; if it is UTF-16 without a byte-order mark, "
               & "read it with /CHARSET=UTF-16LE or /CHARSET=UTF-16BE";
         end if;
      end loop;
      return Strip_BOM_8 (Read_Whole_File (File_Name));
   end Detect_And_Load;

   function Load_UTF8 (File_Name, Charset : String) return GNAT.Strings.String_Access
   is
      UC : constant String :=
         Ada.Characters.Handling.To_Upper
            (Ada.Strings.Fixed.Trim (Charset, Ada.Strings.Both));
   begin
      if UC = "" or else UC = "AUTO" then
         return Detect_And_Load (File_Name);
      elsif UC = "UTF-16" then
         return Convert
            (File_Name,
             (if Read_Head (File_Name, 2) = Ada.Strings.UTF_Encoding.BOM_16BE
              then "UTF-16BE" else "UTF-16LE"));
      else
         return Convert (File_Name, UC);
      end if;
   end Load_UTF8;

end SData_Core.File_IO.Text_Load;
