--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

--  Reader for Quinlan's C4.5 / C5.0 (See5) format: a ".names" file that
--  declares the attributes, paired with a ".data" / ".test" / ".cases" file
--  of comma-separated cases (sdata spec 2026-12-28-c5-input-format-design).
--  Read-only: there is no writer.
package SData_Core.File_IO.C5 is

   --  True for the extensions .data, .test and .cases, in any case.
   function Is_C5_Extension (File_Name : String) return Boolean;

   --  The names-file candidates for Data_File, in try order: the data file's
   --  path with its extension replaced by ".names".  An all-uppercase
   --  extension tries ".NAMES" first, then ".names"; otherwise the reverse.
   procedure Names_Candidates
      (Data_File : String; First, Second : out Unbounded_String);

   --  The first candidate that exists as an ordinary file, or "" if neither.
   function Find_Names_Partner (Data_File : String) return String;

   --  Loads Data_File into the global Data Table, with the columns and types
   --  declared by Names_File.  Charset applies to both files.  Skip_Rows and
   --  Max_Rows count data cases.  Nscan_Rows is not used (types come from
   --  the names file); a nonzero value only prints a note.  Missing_Tokens
   --  and Declared_Types are USE's /MISSING= and /TYPES=.  Raises
   --  SData_Core.Script_Error, before the table is touched, when the names
   --  file does not parse.
   pragma Annotate (GNATcheck, Exempt_On, "Too_Many_Parameters",
                    "Mirrors Open_Input; parameters 3-8 are optional with "
                    & "safe defaults and the caller uses named notation");
   procedure Parse_C5 (Data_File      : String;
                       Names_File     : String;
                       Charset        : String  := "";
                       Skip_Rows      : Natural := 0;
                       Max_Rows       : Natural := 0;
                       Nscan_Rows     : Natural := 0;
                       Missing_Tokens : String  := "";
                       Declared_Types : String  := "");
   pragma Annotate (GNATcheck, Exempt_Off, "Too_Many_Parameters");

end SData_Core.File_IO.C5;
