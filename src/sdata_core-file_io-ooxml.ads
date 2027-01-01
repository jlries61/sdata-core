--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with SData_Core.Table;

package SData_Core.File_IO.OOXML is

   procedure Parse_OOXML (File_Name      : String;
                          Sheet_Name     : String  := "";
                          Skip_Rows      : Natural := 0;
                          Max_Rows       : Natural := 0;
                          Declared_Types : String  := "";
                          Missing_Tokens : String  := "";
                          Column_Prefix  : String  := "COL");
   --  Column_Prefix: see File_IO.CSV.Parse_CSV (ADR-0032).

   procedure Write_OOXML (File_Name     : String;
                          Sheet_Name    : String := "Sheet1";
                          Decimals      : Integer := -1;
                          Missing_Token : String  := "";
                          View          : SData_Core.Table.Table_View :=
                             SData_Core.Table.Default_View);

end SData_Core.File_IO.OOXML;