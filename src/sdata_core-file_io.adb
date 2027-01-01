--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with SData_Core.IO;                use SData_Core.IO;
with SData_Core.Table;             use SData_Core.Table;
with SData_Core.Values;            use SData_Core.Values;
with SData_Core.File_IO.CSV;       use SData_Core.File_IO.CSV;
with SData_Core.File_IO.ODF;       use SData_Core.File_IO.ODF;
with SData_Core.File_IO.OOXML;     use SData_Core.File_IO.OOXML;
with SData_Core.File_IO.C5;

package body SData_Core.File_IO is

   procedure Open_Input (File_Name      : String;
                         Fmt            : Format_Type;
                         Sheet_Name     : String  := "";
                         Delimiter      : String  := ",";
                         Read_Header    : Boolean := True;
                         Charset        : String  := "";
                         Skip_Rows      : Natural := 0;
                         Max_Rows       : Natural := 0;
                         Nscan_Rows     : Natural := 0;
                         Missing_Tokens : String  := "";
                         Declared_Types : String  := "";
                         Fmt_Specified  : Boolean := False;
                         Column_Prefix  : String  := "COL") is
      Actual_Fmt : Format_Type := Fmt;
      Ext_Idx    : Natural := 0;
      U_Name     : constant String := To_Upper (File_Name);
      Is_C5_Ext  : constant Boolean := C5.Is_C5_Extension (File_Name);
      --  The names-file partner, looked up once: it decides the extension
      --  rule below and is the file the C5 reader opens.
      Partner    : constant String :=
         (if Is_C5_Ext or else Fmt = SData_Core.Config.C5
          then C5.Find_Names_Partner (File_Name) else "");
   begin
      if U_Name = "MOCK" or else U_Name = "MOCK_DATA" then
         Clear;
         Add_Column ("ID",     Col_Integer);
         Add_Column ("NAME$",  Col_String);
         Add_Column ("SALARY", Col_Numeric);
         for I in 1 .. 3 loop
            Add_Row;
            Set_Value (I, "ID",
               (Kind => Val_Integer, Int_Val => Int (I)));
            Set_Value (I, "SALARY",
               (Kind    => Val_Numeric,
                Num_Val => 50000.0 + Real (I - 1) * 10000.0));
         end loop;
         Set_Value (1, "NAME$",
            (Kind    => Val_String,
             Str_Val => To_Unbounded_String ("Alice")));
         Set_Value (2, "NAME$",
            (Kind    => Val_String,
             Str_Val => To_Unbounded_String ("Bob")));
         Set_Value (3, "NAME$",
            (Kind    => Val_String,
             Str_Val => To_Unbounded_String ("Charlie")));
         Put_Line ("Generating mock data...");
         return;
      end if;

      for I in reverse File_Name'Range loop
         if File_Name (I) = '.' then
            Ext_Idx := I;
            exit;
         end if;
      end loop;

      if Is_C5_Ext then
         --  An explicit format decides; otherwise C5 only with a partner,
         --  so a .data file without one keeps loading as Fmt (CSV).
         if not Fmt_Specified and then Partner /= "" then
            Actual_Fmt := SData_Core.Config.C5;
         end if;
      elsif Ext_Idx > 0 then
         declare
            Ext : constant String := File_Name (Ext_Idx + 1 .. File_Name'Last);
         begin
            if Ext = "csv" then
               Actual_Fmt := SData_Core.Config.CSV;
            elsif Ext = "ods" or else Ext = "odf" then
               Actual_Fmt := SData_Core.Config.ODF;
            elsif Ext = "xlsx" or else Ext = "ooxml" then
               Actual_Fmt := SData_Core.Config.OOXML;
            end if;
         end;
      end if;

      case Actual_Fmt is
         when SData_Core.Config.CSV =>
            Parse_CSV (File_Name, Delimiter, Read_Header, Charset,
                       Skip_Rows, Max_Rows, Nscan_Rows, Missing_Tokens,
                       Declared_Types, Column_Prefix);
         when SData_Core.Config.ODF =>
            Parse_ODF (File_Name, Sheet_Name, Skip_Rows, Max_Rows,
                       Declared_Types, Missing_Tokens, Column_Prefix);
         when SData_Core.Config.OOXML =>
            Parse_OOXML (File_Name, Sheet_Name, Skip_Rows, Max_Rows,
                         Declared_Types, Missing_Tokens, Column_Prefix);
         when SData_Core.Config.C5 =>
            declare
               First, Second : Unbounded_String;
            begin
               if Partner = "" then
                  C5.Names_Candidates (File_Name, First, Second);
                  raise SData_Core.Script_Error with
                     "C5: names file not found for """ & File_Name
                     & """ (tried """ & To_String (First) & """, """
                     & To_String (Second) & """)";
               end if;
               C5.Parse_C5 (File_Name, Partner,
                            Charset        => Charset,
                            Skip_Rows      => Skip_Rows,
                            Max_Rows       => Max_Rows,
                            Nscan_Rows     => Nscan_Rows,
                            Missing_Tokens => Missing_Tokens,
                            Declared_Types => Declared_Types);
            end;
      end case;

      Put_Line ("Dataset opened: " & File_Name);
   end Open_Input;

   -----------------
   -- Open_Output --
   -----------------
   procedure Open_Output (File_Name       : String;
                          Fmt             : Format_Type;
                          Sheet_Name      : String  := "";
                          Delimiter       : String  := ",";
                          Write_Header    : Boolean := True;
                          Allow_Overwrite : Boolean := True;
                          Charset         : String  := "";
                          Decimals        : Integer := -1;
                          Missing_Token   : String  := "";
                          View            : SData_Core.Table.Table_View :=
                             SData_Core.Table.Default_View;
                          Honor_Extension : Boolean := True) is
      Actual_Fmt : Format_Type := Fmt;
      Ext_Idx    : Natural := 0;
      Sname      : constant String :=
         (if Sheet_Name = "" then "Sheet1" else Sheet_Name);
   begin
      for I in reverse File_Name'Range loop
         if File_Name (I) = '.' then
            Ext_Idx := I;
            exit;
         end if;
      end loop;

      if Honor_Extension and then Ext_Idx > 0 then
         declare
            Ext : constant String := File_Name (Ext_Idx + 1 .. File_Name'Last);
         begin
            if Ext = "csv" then
               Actual_Fmt := SData_Core.Config.CSV;
            elsif Ext = "ods" or else Ext = "odf" then
               Actual_Fmt := SData_Core.Config.ODF;
            elsif Ext = "xlsx" or else Ext = "ooxml" then
               Actual_Fmt := SData_Core.Config.OOXML;
            end if;
         end;
      end if;

      case Actual_Fmt is
         when SData_Core.Config.CSV =>
            Write_CSV (File_Name, Delimiter, Write_Header, Allow_Overwrite,
                       Charset, Decimals, Missing_Token, View);
         when SData_Core.Config.ODF =>
            Write_ODF (File_Name, Sname, Decimals, Missing_Token, View);
         when SData_Core.Config.OOXML =>
            Write_OOXML (File_Name, Sname, Decimals, Missing_Token, View);
         when SData_Core.Config.C5 =>
            raise SData_Core.Script_Error with "C5 format is read-only (USE only)";
      end case;
   end Open_Output;

end SData_Core.File_IO;