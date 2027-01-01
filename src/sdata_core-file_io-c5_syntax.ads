--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

--  Pure parser for the C4.5/C5.0 ".names" schema grammar (no file I/O).
package SData_Core.File_IO.C5_Syntax is

   package String_Vecs is new Ada.Containers.Vectors (Positive, Unbounded_String);

   type Attr_Kind is (Attr_Continuous, Attr_Value_List, Attr_Discrete_N,
                      Attr_Ignore, Attr_Date, Attr_Time, Attr_Timestamp,
                      Attr_Label, Attr_Computed);

   type Attribute is record
      Name   : Unbounded_String;      --  escapes removed, trimmed, original case
      Kind   : Attr_Kind;
      Values : String_Vecs.Vector;    --  Attr_Value_List only; escapes removed
   end record;

   package Attribute_Vecs is new Ada.Containers.Vectors (Positive, Attribute);

   type Class_Form is (Class_Target_Attribute, Class_Value_List);

   type Names_Schema is record
      Attributes          : Attribute_Vecs.Vector;
      Form                : Class_Form := Class_Value_List;
      Target_Name         : Unbounded_String;    --  Form = Class_Target_Attribute
      Class_Values        : String_Vecs.Vector;  --  Form = Class_Value_List
      Has_Include_Exclude : Boolean := False;
   end record;

   --  Raises SData_Core.Script_Error
   --  "C5: ""<Source>"", line N: <detail>: ""<offending text>""", the text
   --  being the declaration parsed (comments dropped, blanks collapsed, cut
   --  to 40 bytes with "..."); a file with no class line has no offending
   --  text, and the message ends after <detail>.
   function Parse_Names (Text : String; Source : String) return Names_Schema;

   --  Fields one data case consumes: non-computed attributes, + 1 for
   --  Class_Value_List.
   function Expected_Fields (Schema : Names_Schema) return Natural;

   --  Splits one physical data line into trimmed, unescaped fields.
   --  Unescaped ',' separates; '\' escapes; unescaped '|' starts a comment to
   --  end of line; a trailing CR is dropped; one trailing unescaped '.' at the
   --  end of the line is dropped.  '"' is an ordinary character.  A blank or
   --  comment-only line yields an empty vector.
   procedure Split_Data_Line (Line : String; Fields : out String_Vecs.Vector);

end SData_Core.File_IO.C5_Syntax;
