--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling;      use Ada.Characters.Handling;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Maps;
with GNAT.Strings;
with SData_Core.CSV;
with SData_Core.IO;
with SData_Core.Table;             use SData_Core.Table;
with SData_Core.Values;            use SData_Core.Values;
with SData_Core.File_IO.Helpers;   use SData_Core.File_IO.Helpers;
with SData_Core.File_IO.Text_Load;
with SData_Core.File_IO.C5_Syntax; use SData_Core.File_IO.C5_Syntax;

package body SData_Core.File_IO.C5 is

   --  Each capped warning family prints at most this many lines per file,
   --  then one total line (the CSV reader's ADR-0020 cap).
   Warn_Cap : constant := 10;

   type Name_Array is array (Positive range <>) of Unbounded_String;
   type Set_Array  is array (Positive range <>) of Name_Sets.Set;
   type Bool_Array is array (Positive range <>) of Boolean;

   --  One entry per data field (= per table column), in field order.
   type Layout (N : Natural) is record
      Names   : Name_Array (1 .. N);          --  final column names
      Types   : Column_Type_Array (1 .. N);
      Checked : Bool_Array (1 .. N);          --  value list: validate values
      Allowed : Set_Array (1 .. N);           --  the declared values
      Target  : Natural := 0;                 --  form (a): the target column
   end record;

   ---------------------------------------------------------------------------
   --  File pairing
   ---------------------------------------------------------------------------

   --  Index of the '.' that starts File_Name's extension, or 0 if it has none.
   function Ext_Dot (File_Name : String) return Natural is
   begin
      for I in reverse File_Name'Range loop
         if File_Name (I) = '.' then
            return I;
         elsif File_Name (I) = '/' or else File_Name (I) = '\' then
            return 0;
         end if;
      end loop;
      return 0;
   end Ext_Dot;

   function Is_C5_Extension (File_Name : String) return Boolean is
      D : constant Natural := Ext_Dot (File_Name);
   begin
      if D = 0 then
         return False;
      end if;
      declare
         E : constant String := To_Lower (File_Name (D + 1 .. File_Name'Last));
      begin
         return E = "data" or else E = "test" or else E = "cases";
      end;
   end Is_C5_Extension;

   procedure Names_Candidates
      (Data_File : String; First, Second : out Unbounded_String)
   is
      D     : constant Natural := Ext_Dot (Data_File);
      Stem  : constant String :=
         (if D = 0 then Data_File else Data_File (Data_File'First .. D - 1));
      Ext   : constant String :=
         (if D = 0 then "" else Data_File (D + 1 .. Data_File'Last));
      Upper : constant Boolean :=
         Ext /= To_Lower (Ext) and then Ext = To_Upper (Ext);
   begin
      if Upper then
         First  := To_Unbounded_String (Stem & ".NAMES");
         Second := To_Unbounded_String (Stem & ".names");
      else
         First  := To_Unbounded_String (Stem & ".names");
         Second := To_Unbounded_String (Stem & ".NAMES");
      end if;
   end Names_Candidates;

   function Find_Names_Partner (Data_File : String) return String is
      use Ada.Directories;
      First, Second : Unbounded_String;

      function Is_File (Name : String) return Boolean is
      begin
         return Exists (Name) and then Kind (Name) = Ordinary_File;
      exception
         when others => return False;
      end Is_File;
   begin
      Names_Candidates (Data_File, First, Second);
      if Is_File (To_String (First)) then
         return To_String (First);
      elsif Is_File (To_String (Second)) then
         return To_String (Second);
      end if;
      return "";
   end Find_Names_Partner;

   ---------------------------------------------------------------------------
   --  Schema
   ---------------------------------------------------------------------------

   function Read_Schema (Names_File, Charset : String) return Names_Schema is
      Text   : GNAT.Strings.String_Access :=
         Text_Load.Load_UTF8 (Names_File, Charset);
      Schema : Names_Schema;
   begin
      Schema := Parse_Names (Text.all, Names_File);
      GNAT.Strings.Free (Text);
      return Schema;
   exception
      when others =>
         GNAT.Strings.Free (Text);
         raise;
   end Read_Schema;

   procedure Report_Schema_Notes (Schema : Names_Schema; Names_File : String) is
      Computed : Unbounded_String;
   begin
      for A of Schema.Attributes loop
         if A.Kind = Attr_Computed then
            if Length (Computed) > 0 then
               Append (Computed, ", ");
            end if;
            Append (Computed, A.Name);
         end if;
      end loop;
      if Length (Computed) > 0 then
         SData_Core.IO.Put_Line_Error
            ("Note: """ & Names_File & """: computed attribute(s) not "
             & "evaluated, no column created: " & To_String (Computed));
      end if;
      if Schema.Has_Include_Exclude then
         SData_Core.IO.Put_Line_Error
            ("Warning: """ & Names_File & """: ""attributes included/excluded"""
             & " ignored -- all attributes are loaded");
      end if;
   end Report_Schema_Notes;

   --  The type before /TYPES=: a name already ending in $ or % follows the
   --  usual suffix rule (as a CSV header does); otherwise continuous is
   --  numeric and every other kind is character.
   function Initial_Type (Name : String; Kind : Attr_Kind) return Column_Type is
   begin
      if Name'Length > 0 and then Name (Name'Last) = '$' then
         return Col_String;
      elsif Name'Length > 0 and then Name (Name'Last) = '%' then
         return Col_Integer;
      elsif Kind = Attr_Continuous then
         return Col_Numeric;
      end if;
      return Col_String;
   end Initial_Type;

   --  Base & Suffix, fitted to Max_Name_Len: a longer name has its base cut
   --  (with the Safe_Name warning); a name already in Seen has the end of
   --  its base replaced by _2, _3, ... (with a warning), so no column is lost.
   function Fit_Name
      (Base, Suffix : String;
       Seen         : in out Name_Sets.Set;
       File_Name    : String) return String
   is
      Max_Base : constant Natural := SData_Core.Max_Name_Len - Suffix'Length;
      Name     : Unbounded_String := To_Unbounded_String (Base & Suffix);
   begin
      if Base'Length > Max_Base then
         SData_Core.IO.Put_Line_Error
            ("Warning: column name """ & UTF8_Prefix (Base & Suffix, 20)
             & "..."" is" & Natural'Image (Base'Length + Suffix'Length)
             & " characters long; truncated to"
             & Natural'Image (SData_Core.Max_Name_Len));
         Name := To_Unbounded_String (UTF8_Prefix (Base, Max_Base) & Suffix);
      end if;
      if Seen.Contains (To_Upper (To_String (Name))) then
         declare
            Taken : constant String := To_String (Name);
            K     : Positive := 2;
         begin
            loop
               declare
                  Tail : constant String :=
                     "_" & Ada.Strings.Fixed.Trim (K'Img, Ada.Strings.Both);
                  Cand : constant String :=
                     UTF8_Prefix (Base, Max_Base - Tail'Length) & Tail & Suffix;
               begin
                  if not Seen.Contains (To_Upper (Cand)) then
                     Name := To_Unbounded_String (Cand);
                     exit;
                  end if;
               end;
               K := K + 1;
            end loop;
            SData_Core.IO.Put_Line_Error
               ("Warning: """ & File_Name & """: duplicate column name """
                & Taken & """ -- renamed """ & To_String (Name) & """");
         end;
      end if;
      Seen.Insert (To_Upper (To_String (Name)));
      return To_String (Name);
   end Fit_Name;

   --  The name suffix a column of type T carries: "$", "%" or none.
   function Suffix_Of (T : Column_Type) return String is
      (case T is
          when Col_String  => "$",
          when Col_Integer => "%",
          when Col_Numeric => "");

   --  Fills L from the schema: one column per non-computed attribute, plus
   --  CLASS$ for the class-value-list form.  The names are fitted (cut to
   --  64, collision tails) first; /TYPES= then matches those fitted names
   --  (spec 4.3: the names as finally loaded); a column whose type it
   --  changes takes the new suffix, refitted.
   procedure Build_Layout
      (Schema    : Names_Schema;
       Declared  : Declared_Vecs.Vector;
       Data_File : String;
       L         : in out Layout)
   is
      Raw    : Name_Vecs.Vector;   --  names as written
      Bases  : Name_Vecs.Vector;   --  fitted names, type suffix removed
      Match  : Name_Vecs.Vector;   --  fitted names, for /TYPES= matching
      Locked : Lock_Array (1 .. L.N);
      Seen   : Name_Sets.Set;
      C      : Natural := 0;

      procedure Add (Name : Unbounded_String; Kind : Attr_Kind;
                     Values : String_Vecs.Vector) is
      begin
         C := C + 1;
         Raw.Append (Name);
         L.Types (C)   := Initial_Type (To_String (Name), Kind);
         L.Checked (C) := Kind = Attr_Value_List;
         for V of Values loop
            L.Allowed (C).Include (To_String (V));
         end loop;
      end Add;
   begin
      for A of Schema.Attributes loop
         if A.Kind /= Attr_Computed then
            Add (A.Name, A.Kind, A.Values);
            if Schema.Form = Class_Target_Attribute and then L.Target = 0
               and then A.Name = Schema.Target_Name
            then
               L.Target := C;
            end if;
         end if;
      end loop;
      if Schema.Form = Class_Value_List then
         Add (To_Unbounded_String ("CLASS"), Attr_Value_List, Schema.Class_Values);
      end if;

      for I in 1 .. L.N loop
         declare
            Name : constant String := To_String (Raw (I));
            Base : constant String := Strip_Type_Suffix (Name);
            Own  : constant String := Name (Name'First + Base'Length .. Name'Last);
            Fit  : constant String :=
               Fit_Name (Base, Suffix_Of (L.Types (I)), Seen, Data_File);
            Cut  : constant String :=
               Fit (Fit'First .. Fit'Last - Suffix_Of (L.Types (I))'Length);
         begin
            Bases.Append (To_Unbounded_String (Cut));
            --  The name's own suffix, if it had one, so /TYPES= can note a
            --  conflict with it (as for a CSV header); the suffix the type
            --  mapping added is not the file's own declaration.
            Match.Append (To_Unbounded_String (Cut & Own));
         end;
      end loop;

      Apply_Declared_Types (Declared, Match, L.Types, Locked, Data_File);

      Seen.Clear;
      for I in 1 .. L.N loop
         L.Names (I) := To_Unbounded_String
            (Fit_Name (To_String (Bases (I)), Suffix_Of (L.Types (I)),
                       Seen, Data_File));
      end loop;
   end Build_Layout;

   ---------------------------------------------------------------------------
   --  Data
   ---------------------------------------------------------------------------

   procedure Load_Data
      (Data_File, Charset : String;
       L                  : Layout;
       Skip_Rows          : Natural;
       Max_Rows           : Natural;
       Missing_List       : Missing_Token_Vecs.Vector)
   is
      Text       : GNAT.Strings.String_Access :=
         Text_Load.Load_UTF8 (Data_File, Charset);
      Fields     : String_Vecs.Vector;
      Line_No    : Natural := 0;   --  physical line, blank and comment ones too
      Case_No    : Natural := 0;   --  cases seen in the file, skipped ones too
      Rows       : Natural := 0;   --  cases loaded
      Coercions  : Natural := 0;
      Undeclared : Natural := 0;
      Bad_Counts : Natural := 0;
      Matches    : Natural := 0;

      --  Warnings cite the physical line of the data file (R8), so a blank
      --  or comment line ahead of a case is counted.
      function Line_Where return String is
         ("Warning: """ & Data_File & """, line" & Natural'Image (Line_No));

      function Where (Col : Positive) return String is
         (Line_Where & ", column """ & To_String (L.Names (Col)) & """: ");

      --  F09: the CSV reader's out-of-range warning (uncapped, as there).
      procedure Check_Range (Col : Positive; F : String; Num : Real) is
         Loss : constant String := Range_Loss (F, Num);
      begin
         if Loss /= "" then
            SData_Core.IO.Put_Line_Error
               (Where (Col) & "value """ & F & """ " & Loss);
         end if;
      end Check_Range;

      procedure Set (Col : Positive; V : Value) is
      begin
         Set_Value_By_Col (Row_Count, Col, V);
      end Set;

      procedure Non_Numeric (Col : Positive; F : String; Kind_Word : String) is
      begin
         Coercions := Coercions + 1;
         if Coercions <= Warn_Cap then
            SData_Core.IO.Put_Line_Error
               (Where (Col) & "non-numeric value """ & F & """ in " & Kind_Word
                & " column -- stored as missing");
         end if;
      end Non_Numeric;

      --  The CSV reader's integer rules (exact digits, else truncate a
      --  number with a warning, else missing).
      procedure Store_Integer (Col : Positive; F : String) is
         Exact : Int;
         Num   : Real;
      begin
         if Try_Exact_Int (F, Exact) then
            Set (Col, (Kind => Val_Integer, Int_Val => Exact));
         elsif SData_Core.CSV.Try_Fast_Float (F, Num) then
            if Num /= Real'Truncation (Num) then
               SData_Core.IO.Put_Line_Error
                  (Where (Col) & "non-integer value """ & F
                   & """ in integer column -- truncated");
            end if;
            Check_Range (Col, F, Num);
            Set (Col, (Kind => Val_Numeric, Num_Val => Num));
         else
            Non_Numeric (Col, F, "integer");
         end if;
      exception
         when Constraint_Error =>
            SData_Core.IO.Put_Line_Error
               (Where (Col) & "value """ & F
                & """ out of integer range -- stored as missing");
      end Store_Integer;

      procedure Store_Text (Col : Positive; F : String) is
      begin
         if L.Checked (Col) and then not L.Allowed (Col).Contains (F) then
            Undeclared := Undeclared + 1;
            if Undeclared <= Warn_Cap then
               SData_Core.IO.Put_Line_Error
                  (Where (Col) & "value """ & F
                   & """ is not declared in the names file -- kept");
            end if;
         end if;
         Set (Col, (Kind => Val_String, Str_Val => To_Unbounded_String (F)));
      end Store_Text;

      --  A new row starts all-missing, so a missing field stores nothing.
      procedure Store_Field (Col : Positive; F : String) is
         Num : Real;
      begin
         if F = "" or else F = "?" or else F = "N/A" then
            return;
         elsif L.Types (Col) = Col_String then
            Store_Text (Col, F);
         elsif Is_Declared_Missing (Missing_List, F) then
            Matches := Matches + 1;
         elsif L.Types (Col) = Col_Integer then
            Store_Integer (Col, F);
         elsif SData_Core.CSV.Try_Fast_Float (F, Num) then
            Check_Range (Col, F, Num);
            Set (Col, (Kind => Val_Numeric, Num_Val => Num));
         else
            Non_Numeric (Col, F, "numeric");
         end if;
      end Store_Field;

      procedure Check_Count (K : Natural) is
      begin
         if K = L.N then
            return;
         end if;
         Bad_Counts := Bad_Counts + 1;
         if Bad_Counts > Warn_Cap then
            return;
         elsif K < L.N then
            SData_Core.IO.Put_Line_Error
               (Line_Where & ":" & Natural'Image (K) & " of" & Natural'Image (L.N)
                & " expected fields -- missing columns set to missing");
         else
            SData_Core.IO.Put_Line_Error
               (Line_Where & ":" & Natural'Image (K) & " fields, expected"
                & Natural'Image (L.N) & " -- extra fields ignored");
         end if;
      end Check_Count;

      procedure Process_Line (Line : String) is
      begin
         Line_No := Line_No + 1;
         Split_Data_Line (Line, Fields);
         if Fields.Is_Empty then
            return;   --  blank or comment-only line
         end if;
         Case_No := Case_No + 1;
         if Case_No <= Skip_Rows then
            return;
         end if;
         Rows := Rows + 1;
         Add_Row;
         SData_Core.IO.Show_Progress ("USE", Rows);
         Check_Count (Natural (Fields.Length));
         for I in 1 .. Natural'Min (Natural (Fields.Length), L.N) loop
            Store_Field (I, To_String (Fields (I)));
         end loop;
      end Process_Line;

      procedure Report_Totals is
      begin
         if Coercions > Warn_Cap then
            SData_Core.IO.Put_Line_Error
               ("Warning: """ & Data_File & """:"
                & Natural'Image (Coercions - Warn_Cap)
                & " additional non-numeric-value warning(s) suppressed ("
                & Ada.Strings.Fixed.Trim (Natural'Image (Warn_Cap), Ada.Strings.Left)
                & " shown," & Natural'Image (Coercions) & " total)");
         end if;
         if Undeclared > Warn_Cap then
            SData_Core.IO.Put_Line_Error
               ("Warning: """ & Data_File & """:" & Natural'Image (Undeclared)
                & " undeclared value(s) in total");
         end if;
         if Bad_Counts > Warn_Cap then
            SData_Core.IO.Put_Line_Error
               ("Warning: """ & Data_File & """:" & Natural'Image (Bad_Counts)
                & " case(s) with the wrong field count in total");
         end if;
         if Matches > 0 then
            SData_Core.IO.Put_Line_Error
               ("Note: """ & Data_File & """:" & Natural'Image (Matches)
                & " value(s) matched a declared MISSING token");
         end if;
      end Report_Totals;

      --  A line ends at LF, CRLF or a lone CR (classic-Mac text), as in the
      --  CSV reader's record reader.
      Line_Ends : constant Ada.Strings.Maps.Character_Set :=
         Ada.Strings.Maps.To_Set (ASCII.CR & ASCII.LF);
      Pos : Positive := Text'First;
      E   : Natural;
   begin
      Clear;
      for I in 1 .. L.N loop
         Add_Column (To_String (L.Names (I)), L.Types (I));
      end loop;
      while Pos <= Text'Last loop
         exit when Max_Rows > 0 and then Rows >= Max_Rows;
         E := Ada.Strings.Fixed.Index (Text (Pos .. Text'Last), Line_Ends);
         if E = 0 then
            Process_Line (Text (Pos .. Text'Last));
            exit;
         end if;
         Process_Line (Text (Pos .. E - 1));
         Pos := E + 1;
         if Text (E) = ASCII.CR and then Pos <= Text'Last
            and then Text (Pos) = ASCII.LF
         then
            Pos := Pos + 1;
         end if;
      end loop;
      Report_Totals;
      GNAT.Strings.Free (Text);
   exception
      when others =>
         GNAT.Strings.Free (Text);
         raise;
   end Load_Data;

   procedure Parse_C5 (Data_File      : String;
                       Names_File     : String;
                       Charset        : String  := "";
                       Skip_Rows      : Natural := 0;
                       Max_Rows       : Natural := 0;
                       Nscan_Rows     : Natural := 0;
                       Missing_Tokens : String  := "";
                       Declared_Types : String  := "")
   is
      Missing_List : Missing_Token_Vecs.Vector;
      Declared     : Declared_Vecs.Vector;
   begin
      Parse_Missing_Tokens (Missing_Tokens, Missing_List);
      Parse_Declared_Types (Declared_Types, Declared);
      if Nscan_Rows > 0 then
         SData_Core.IO.Put_Line_Error
            ("Note: /NSCAN= does not apply to C5 input "
             & "(types come from the names file)");
      end if;
      declare
         Schema : constant Names_Schema := Read_Schema (Names_File, Charset);
         L      : Layout (Expected_Fields (Schema));
      begin
         Report_Schema_Notes (Schema, Names_File);
         Build_Layout (Schema, Declared, Data_File, L);
         Load_Data (Data_File, Charset, L, Skip_Rows, Max_Rows, Missing_List);
         if L.Target > 0 then
            --  The table's own spelling of the name, as NAMES shows it.
            SData_Core.IO.Put_Line
               ("Target attribute: " & Column_Name (L.Target));
         end if;
      end;
   end Parse_C5;

end SData_Core.File_IO.C5;
