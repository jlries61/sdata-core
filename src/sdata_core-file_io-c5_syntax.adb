--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with GNAT.Strings;
with SData_Core.File_IO.Helpers;

package body SData_Core.File_IO.C5_Syntax is

   ---------------------------------------------------------------------------
   --  Scanner: characters -> tokens
   ---------------------------------------------------------------------------

   type Token_Kind is (Tok_Text, Tok_Comma, Tok_Colon, Tok_Assign, Tok_Period);

   type Token is record
      Kind    : Token_Kind;
      Text    : Unbounded_String;   --  Tok_Text only; escapes removed, trimmed
      Escaped : Boolean := False;   --  Tok_Text: any character was escaped
      Line    : Positive;
      First   : Positive;           --  where the token is in the source text
      Last    : Natural;
   end record;

   package Token_Vecs is new Ada.Containers.Vectors (Positive, Token);

   function Is_Space (C : Character) return Boolean is
     (C = ' ' or else C = ASCII.HT or else C = ASCII.CR or else C = ASCII.LF
      or else C = ASCII.FF or else C = ASCII.VT);

   --  True when Text (At_Pos) ends a line: an LF, or a CR not followed by
   --  an LF (classic-Mac text), as in the CSV reader.  The CR of a CRLF is
   --  not a line end; its LF is.
   function Is_Line_End (Text : String; At_Pos : Positive) return Boolean is
     (Text (At_Pos) = ASCII.LF
      or else (Text (At_Pos) = ASCII.CR
               and then (At_Pos = Text'Last or else Text (At_Pos + 1) /= ASCII.LF)));

   --  Offending text longer than this many bytes is cut, with "...".
   Max_Offending : constant := 40;

   --  The source text of Decl's tokens, as an error message quotes it:
   --  comments dropped, whitespace runs (line breaks too) made one blank,
   --  trimmed, and cut to Max_Offending bytes with "..." if longer.
   function Offending (Text : String; Decl : Token_Vecs.Vector) return String
   is
      Result : Unbounded_String;
      I      : Natural;
      Last   : Natural;
      Blank  : Boolean := False;
   begin
      if Decl.Is_Empty then
         return "";
      end if;
      I    := Decl.First_Element.First;
      Last := Decl.Last_Element.Last;
      while I <= Last loop
         if Text (I) = '|' then
            while I <= Last and then not Is_Line_End (Text, I) loop
               I := I + 1;
            end loop;
            Blank := True;
         elsif Is_Space (Text (I)) then
            Blank := True;
         else
            if Blank and then Length (Result) > 0 then
               Append (Result, ' ');
            end if;
            Blank := False;
            Append (Result, Text (I));
            if Text (I) = '\' and then I < Last then
               I := I + 1;
               Append (Result, Text (I));
            end if;
         end if;
         I := I + 1;
      end loop;
      declare
         R : constant String := To_String (Result);
      begin
         if R'Length > Max_Offending then
            return SData_Core.File_IO.Helpers.UTF8_Prefix (R, Max_Offending)
                   & "...";
         end if;
         return R;
      end;
   end Offending;

   --  Raises Script_Error "C5: "<Source>", line N: <Detail>: "<text>"",
   --  where <text> is the declaration being parsed (spec 4.3: names file,
   --  line number and offending text); without one, the last part is left
   --  out.
   procedure Fail (Source : String; Line : Positive; Detail : String;
                   Text : String; Decl : Token_Vecs.Vector) is
      Quote : constant String := Offending (Text, Decl);
   begin
      raise SData_Core.Script_Error with
        "C5: """ & Source & """, line" & Positive'Image (Line) & ": " & Detail
        & (if Quote = "" then "" else ": """ & Quote & """");
   end Fail;

   function Scan (Text : String) return Token_Vecs.Vector is
      Result  : Token_Vecs.Vector;
      Buf     : Unbounded_String;
      Escaped : Boolean := False;
      Line    : Positive := 1;
      Buf_Line : Positive := 1;
      Buf_First : Positive := 1;   --  source span of the text in Buf
      Buf_Last  : Natural := 0;
      I       : Natural := Text'First;

      procedure Flush is
         T : constant String := Ada.Strings.Unbounded.To_String (Buf);
         First : Natural := T'First;
         Last  : Natural := T'Last;
      begin
         while First <= Last and then T (First) = ' ' loop First := First + 1; end loop;
         while Last >= First and then T (Last) = ' ' loop Last := Last - 1; end loop;
         if First <= Last then
            Result.Append ((Kind => Tok_Text,
                            Text => To_Unbounded_String (T (First .. Last)),
                            Escaped => Escaped, Line => Buf_Line,
                            First => Buf_First, Last => Buf_Last));
         end if;
         Buf := Null_Unbounded_String;
         Escaped := False;
      end Flush;

      --  C is the text; From .. I is its source span (From < I for an
      --  escape, whose backslash is at From).
      procedure Add_Char (C : Character; From : Positive) is
      begin
         if Length (Buf) = 0 then
            Buf_Line  := Line;
            Buf_First := From;
         end if;
         Buf_Last := I;
         Append (Buf, C);
      end Add_Char;

      procedure Emit (K : Token_Kind; Width : Positive := 1) is
      begin
         Flush;
         Result.Append ((Kind => K, Text => Null_Unbounded_String,
                         Escaped => False, Line => Line,
                         First => I, Last => I + Width - 1));
      end Emit;

      function Ends_Declaration (At_Pos : Natural) return Boolean is
        (At_Pos >= Text'Last or else Is_Space (Text (At_Pos + 1))
         or else Text (At_Pos + 1) = '|');
   begin
      while I <= Text'Last loop
         declare
            C : constant Character := Text (I);
         begin
            if C = '|' then
               while I <= Text'Last and then not Is_Line_End (Text, I) loop
                  I := I + 1;
               end loop;
               I := I - 1;  --  leave the line end for the main loop
            elsif C = '\' then
               if I < Text'Last then
                  I := I + 1;
                  if Is_Line_End (Text, I) then Line := Line + 1; end if;
                  Add_Char (Text (I), From => I - 1);
                  Escaped := True;
               else
                  Add_Char (C, From => I);
               end if;
            elsif C = ',' then
               Emit (Tok_Comma);
            elsif C = ':' then
               if I < Text'Last and then Text (I + 1) = '=' then
                  Emit (Tok_Assign, Width => 2);
                  I := I + 1;
               else
                  Emit (Tok_Colon);
               end if;
            elsif C = '.' and then Ends_Declaration (I) then
               Emit (Tok_Period);
            elsif Is_Space (C) then
               if Is_Line_End (Text, I) then Line := Line + 1; end if;
               if Length (Buf) > 0 and then Element (Buf, Length (Buf)) /= ' ' then
                  Append (Buf, ' ');
               end if;
            else
               Add_Char (C, From => I);
            end if;
         end;
         I := I + 1;
      end loop;
      Flush;
      return Result;
   end Scan;

   ---------------------------------------------------------------------------
   --  Declaration splitter and interpreter
   ---------------------------------------------------------------------------

   function Lower (S : String) return String renames Ada.Characters.Handling.To_Lower;

   --  True when S is "discrete" followed by one blank and one or more digits.
   function Is_Discrete_N (S : String) return Boolean is
      L : constant String := Lower (S);
      Key : constant String := "discrete ";
   begin
      if L'Length <= Key'Length or else L (L'First .. L'First + Key'Length - 1) /= Key then
         return False;
      end if;
      for K in L'First + Key'Length .. L'Last loop
         if L (K) not in '0' .. '9' then return False; end if;
      end loop;
      return True;
   end Is_Discrete_N;

   --  Classifies a lone type word; Attr_Value_List means "not a keyword".
   function Keyword_Kind (T : Token) return Attr_Kind is
      L : constant String := Lower (To_String (T.Text));
   begin
      if T.Escaped then return Attr_Value_List; end if;
      if    L = "continuous" then return Attr_Continuous;
      elsif L = "ignore"     then return Attr_Ignore;
      elsif L = "date"       then return Attr_Date;
      elsif L = "time"       then return Attr_Time;
      elsif L = "timestamp"  then return Attr_Timestamp;
      elsif L = "label"      then return Attr_Label;
      elsif Is_Discrete_N (L) then return Attr_Discrete_N;
      else return Attr_Value_List;
      end if;
   end Keyword_Kind;

   --  Collects comma-separated Tok_Text items in Decl (First .. Last) into
   --  Vec; any empty item is an error.  When Allow_Ordered, a leading
   --  "[ordered]" prefix on the first item is dropped.
   procedure Collect_Values
     (Decl : Token_Vecs.Vector; First : Positive; Source, Text : String;
      Vec : in out String_Vecs.Vector; Allow_Ordered : Boolean)
   is
      Line : constant Positive := Decl.First_Element.Line;
      Expect_Item : Boolean := True;
      Is_First    : Boolean := True;
   begin
      for K in First .. Decl.Last_Index loop
         declare
            T : constant Token := Decl.Element (K);
         begin
            if T.Kind = Tok_Comma then
               if Expect_Item then
                  Fail (Source, T.Line, "empty value in list", Text, Decl);
               end if;
               Expect_Item := True;
            elsif T.Kind = Tok_Text then
               if not Expect_Item then
                  Fail (Source, T.Line, "unexpected text in list", Text, Decl);
               end if;
               declare
                  V : Unbounded_String := T.Text;
               begin
                  --  The prefix is matched in the source text, so an
                  --  escaped "\[ordered]" stays literal while escapes later
                  --  in the value (e.g. "(\.\.\. 5]") do not block it.
                  if Allow_Ordered and then Is_First
                    and then T.First + 8 <= Text'Last
                    and then Lower (Text (T.First .. T.First + 8)) = "[ordered]"
                  then
                     V := To_Unbounded_String (Ada.Strings.Fixed.Trim (Slice (V, 10, Length (V)), Ada.Strings.Both));
                  end if;
                  if Length (V) > 0 then Vec.Append (V); end if;
               end;
               Expect_Item := False;
            else
               Fail (Source, T.Line, "unexpected ':' in value list", Text, Decl);
            end if;
            Is_First := False;
         end;
      end loop;
      if Vec.Is_Empty or else Expect_Item then
         Fail (Source, Line, (if Vec.Is_Empty then "empty value list"
                              else "empty value in list"), Text, Decl);
      end if;
   end Collect_Values;

   procedure Interpret_Attribute
     (Decl : Token_Vecs.Vector; Source, Text : String;
      Schema : in out Names_Schema)
   is
      Name_Tok : constant Token := Decl.First_Element;
      Attr     : Attribute;
      Name_L   : constant String := Lower (To_String (Name_Tok.Text));
   begin
      if Decl.Element (2).Kind = Tok_Assign then
         Schema.Attributes.Append
           ((Name => Name_Tok.Text, Kind => Attr_Computed,
             Values => String_Vecs.Empty_Vector));
         return;
      end if;
      if not Name_Tok.Escaped
        and then (Name_L = "attributes included" or else Name_L = "attributes excluded")
      then
         Schema.Has_Include_Exclude := True;
         return;
      end if;
      Attr.Name := Name_Tok.Text;
      if Decl.Last_Index = 3 and then Decl.Element (3).Kind = Tok_Text
        and then Keyword_Kind (Decl.Element (3)) /= Attr_Value_List
      then
         Attr.Kind := Keyword_Kind (Decl.Element (3));
      else
         Attr.Kind := Attr_Value_List;
         Collect_Values (Decl, 3, Source, Text, Attr.Values, Allow_Ordered => True);
      end if;
      Schema.Attributes.Append (Attr);
   end Interpret_Attribute;

   --  Decides the class-line form once all attributes are known.
   procedure Interpret_Class_Line
     (Decl : Token_Vecs.Vector; Source, Text : String;
      Schema : in out Names_Schema)
   is
      Line : constant Positive := Decl.First_Element.Line;
   begin
      for T of Decl loop
         if T.Kind in Tok_Colon | Tok_Assign then
            Fail (Source, T.Line, "class line must not contain ':'", Text, Decl);
         end if;
      end loop;
      if Decl.Last_Index = 1 then
         declare
            Name : constant Unbounded_String := Decl.First_Element.Text;
         begin
            for A of Schema.Attributes loop
               if A.Name = Name then
                  Schema.Form := Class_Target_Attribute;
                  Schema.Target_Name := Name;
                  return;
               end if;
            end loop;
            Fail (Source, Line,
                  "target attribute """ & To_String (Name) & """ is not declared",
                  Text, Decl);
         end;
      end if;
      Schema.Form := Class_Value_List;
      Collect_Values (Decl, 1, Source, Text, Schema.Class_Values,
                      Allow_Ordered => False);
   end Interpret_Class_Line;

   function Parse_Names (Text : String; Source : String) return Names_Schema is
      Tokens : constant Token_Vecs.Vector := Scan (Text);
      Schema : Names_Schema;
      Decl   : Token_Vecs.Vector;
      Class_Line : Token_Vecs.Vector;
      Have_Class : Boolean := False;

      procedure Finish_Declaration is
      begin
         if Decl.Is_Empty then return; end if;
         if not Have_Class then
            Class_Line := Decl;
            Have_Class := True;
         elsif Decl.Last_Index >= 2 and then Decl.First_Element.Kind = Tok_Text
           and then Decl.Element (2).Kind in Tok_Colon | Tok_Assign
         then
            Interpret_Attribute (Decl, Source, Text, Schema);
         else
            Fail (Source, Decl.First_Element.Line,
                  "expected ':' after attribute name", Text, Decl);
         end if;
         Decl.Clear;
      end Finish_Declaration;

      Skipping_Expr : Boolean := False;
   begin
      for T of Tokens loop
         if T.Kind = Tok_Period then
            Finish_Declaration;
            Skipping_Expr := False;
         elsif Skipping_Expr then
            null;   --  computed-attribute expression: not kept
         else
            Decl.Append (T);
            if T.Kind = Tok_Assign then
               Skipping_Expr := Decl.Last_Index = 2 and then Have_Class;
            end if;
         end if;
      end loop;
      if not Decl.Is_Empty then
         Fail (Source, Decl.First_Element.Line,
               "unterminated declaration (missing '.')", Text, Decl);
      end if;
      if not Have_Class then
         Fail (Source, 1, "missing class line", Text, Token_Vecs.Empty_Vector);
      end if;
      Interpret_Class_Line (Class_Line, Source, Text, Schema);
      return Schema;
   end Parse_Names;

   function Expected_Fields (Schema : Names_Schema) return Natural is
      N : Natural := 0;
   begin
      for A of Schema.Attributes loop
         if A.Kind /= Attr_Computed then N := N + 1; end if;
      end loop;
      if Schema.Form = Class_Value_List then N := N + 1; end if;
      return N;
   end Expected_Fields;

   --  Split_Data_Line's working buffer.  It lives on the heap -- a data line
   --  can be longer than the stack (the whole file is one heap string) -- and
   --  is kept between calls, growing to the longest line seen, so the
   --  per-line cost stays one length check.  The readers run on one task.
   Split_Buf : GNAT.Strings.String_Access := new String (1 .. 4_096);

   procedure Reserve_Split_Buf (N : Natural) is
      use type GNAT.Strings.String_Access;
   begin
      if Split_Buf = null or else Split_Buf'Length < N then
         GNAT.Strings.Free (Split_Buf);   --  null, should the next line fail
         Split_Buf := new String (1 .. (if N > Natural'Last / 2 then N else 2 * N));
      end if;
   end Reserve_Split_Buf;

   procedure Split_Data_Line (Line : String; Fields : out String_Vecs.Vector) is
      Len       : Natural := 0;   --  characters stored in Split_Buf
      Keep      : Natural := 0;   --  Split_Buf (1 .. Keep): through last kept char
      Dot_Last  : Boolean := False; --  Split_Buf (Keep) is an unescaped '.'
      Saw_Comma : Boolean := False;
      Last      : Natural := Line'Last;
      I         : Natural := Line'First;

      procedure Push_Field (Drop_Dot : Boolean) is
         K : Natural := Keep;
      begin
         if Drop_Dot and then Dot_Last and then K > 0 then
            K := K - 1;
            --  Re-trim whitespace exposed before the dropped dot.
            while K > 0 and then (Split_Buf (K) = ' ' or else Split_Buf (K) = Character'Val (9))
            loop
               K := K - 1;
            end loop;
         end if;
         Fields.Append (To_Unbounded_String (Split_Buf (1 .. K)));
         Len := 0;
         Keep := 0;
         Dot_Last := False;
      end Push_Field;

      procedure Add (C : Character; Escaped : Boolean) is
         WS : constant Boolean :=
           not Escaped and then (C = ' ' or else C = Character'Val (9));
      begin
         if WS and then Len = 0 then
            return;   --  leading whitespace
         end if;
         Len := Len + 1;
         Split_Buf (Len) := C;
         if not WS then
            Keep := Len;
            Dot_Last := (C = '.' and then not Escaped);
         end if;
      end Add;
   begin
      Fields.Clear;
      Reserve_Split_Buf (Line'Length);
      if Last >= Line'First and then Line (Last) = Character'Val (13) then
         Last := Last - 1;
      end if;
      while I <= Last loop
         case Line (I) is
            when '|' =>
               exit;
            when ',' =>
               Push_Field (Drop_Dot => False);
               Saw_Comma := True;
            when '\' =>
               if I < Last then
                  I := I + 1;
                  Add (Line (I), Escaped => True);
               else
                  Add ('\', Escaped => True);
               end if;
            when others =>
               Add (Line (I), Escaped => False);
         end case;
         I := I + 1;
      end loop;
      if Saw_Comma or else Keep > 0 then
         Push_Field (Drop_Dot => True);
      end if;
   end Split_Data_Line;

end SData_Core.File_IO.C5_Syntax;
