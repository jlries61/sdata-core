--  Exercises SData_Core.File_IO.C5_Syntax.Parse_Names / Expected_Fields / Split_Data_Line:
--  both class-line forms, escapes, comments, CRLF, every attribute type,
--  and the error catalogue.  Pure string input only.

with Ada.Characters.Latin_1;
with Ada.Exceptions;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Ada.Text_IO;            use Ada.Text_IO;
with GNAT.Strings;
with SData_Core;
with SData_Core.File_IO.C5_Syntax; use SData_Core.File_IO.C5_Syntax;
with Test_Support;           use Test_Support;

procedure C5_Syntax_Tests is

   LF : constant Character := Ada.Characters.Latin_1.LF;
   CR : constant Character := Ada.Characters.Latin_1.CR;

   Target_Text : constant String :=
     "Out.  | c" & LF & "Age: continuous." & LF & "Out: yes,no.";

   function Val (A : Attribute; I : Positive) return String is
     (To_String (A.Values.Element (I)));

   function Attr (S : Names_Schema; I : Positive) return Attribute is
     (S.Attributes.Element (I));

   --  Returns the exception message, or "" when nothing is raised.
   function Error_Of (Text : String) return String is
      S : Names_Schema;
      pragma Unreferenced (S);
   begin
      S := Parse_Names (Text, "t.names");
      return "";
   exception
      when E : SData_Core.Script_Error =>
         return Ada.Exceptions.Exception_Message (E);
   end Error_Of;

   function Kind_Of (Decl : String) return Attr_Kind is
      S : constant Names_Schema :=
        Parse_Names ("T." & LF & Decl & LF & "T: y,n.", "t.names");
   begin
      return Attr (S, 1).Kind;
   end Kind_Of;

   function Has (Msg, Sub : String) return Boolean is
     (Ada.Strings.Fixed.Index (Msg, Sub) > 0);

begin
   Put_Line ("=== C5_Syntax_Tests ===");

   --  Target form
   declare
      S : constant Names_Schema := Parse_Names (Target_Text, "t.names");
   begin
      Assert (S.Form = Class_Target_Attribute, "target: form");
      Assert (To_String (S.Target_Name) = "Out", "target: name");
      Assert (Natural (S.Attributes.Length) = 2, "target: 2 attributes");
      Assert (Attr (S, 1).Kind = Attr_Continuous, "target: Age continuous");
      Assert (Natural (Attr (S, 2).Values.Length) = 2, "target: 2 values");
      Assert (Val (Attr (S, 2), 1) = "yes" and then Val (Attr (S, 2), 2) = "no",
              "target: values yes,no");
      Assert (Expected_Fields (S) = 2, "target: Expected_Fields");
      Assert (not S.Has_Include_Exclude, "target: no include/exclude");
   end;

   --  Classic form
   declare
      S : constant Names_Schema :=
        Parse_Names ("a, b, c." & LF & "X: continuous.", "t.names");
   begin
      Assert (S.Form = Class_Value_List, "classic: form");
      Assert (Natural (S.Class_Values.Length) = 3, "classic: 3 class values");
      Assert (To_String (S.Class_Values.Element (3)) = "c", "classic: value c");
      Assert (Expected_Fields (S) = 2, "classic: Expected_Fields");
   end;

   --  Escapes
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "Dr\. Who\: x: a\,b, c\|d." & LF & "T: y,n.", "t.names");
   begin
      Assert (To_String (Attr (S, 1).Name) = "Dr. Who: x", "escape: name");
      Assert (Val (Attr (S, 1), 1) = "a,b", "escape: value 1");
      Assert (Val (Attr (S, 1), 2) = "c|d", "escape: value 2");
   end;

   --  Ordered list
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "S: [ordered] low, high." & LF & "T: y,n.", "t.names");
   begin
      Assert (Attr (S, 1).Kind = Attr_Value_List, "ordered: kind");
      Assert (Natural (Attr (S, 1).Values.Length) = 2, "ordered: count");
      Assert (Val (Attr (S, 1), 1) = "low" and then Val (Attr (S, 1), 2) = "high",
              "ordered: values");
   end;

   --  Ordered list whose first value contains escapes: the prefix is
   --  still dropped (the KDD Cup 2000 bin declarations have this shape).
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "S: [ordered] (\.\.\. 5], (5 \.\.\. 9]." & LF
         & "T: y,n.", "t.names");
   begin
      Assert (Natural (Attr (S, 1).Values.Length) = 2, "ordered escaped: count");
      Assert (Val (Attr (S, 1), 1) = "(... 5]", "ordered escaped: value 1");
      Assert (Val (Attr (S, 1), 2) = "(5 ... 9]", "ordered escaped: value 2");
   end;

   --  An escaped "\[ordered]" is a literal value, not the prefix.
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "S: \[ordered] low, high." & LF & "T: y,n.", "t.names");
   begin
      Assert (Val (Attr (S, 1), 1) = "[ordered] low", "escaped ordered: literal");
   end;

   --  Multi-line declaration
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "C: red," & LF & "  green," & LF & "  blue." & LF
         & "T: y,n.", "t.names");
   begin
      Assert (Natural (Attr (S, 1).Values.Length) = 3, "multiline: 3 values");
      Assert (Val (Attr (S, 1), 3) = "blue", "multiline: last value");
   end;

   --  CRLF
   declare
      Text : constant String := Target_Text;
      CRLF : Unbounded_String;
   begin
      for C of Text loop
         if C = LF then Append (CRLF, CR & LF); else Append (CRLF, C); end if;
      end loop;
      declare
         S : constant Names_Schema := Parse_Names (To_String (CRLF), "t.names");
      begin
         Assert (To_String (S.Target_Name) = "Out", "crlf: target");
         Assert (Natural (S.Attributes.Length) = 2, "crlf: 2 attributes");
         Assert (Val (Attr (S, 2), 2) = "no", "crlf: value has no CR");
         Assert (To_String (Attr (S, 1).Name) = "Age", "crlf: name has no CR");
      end;
   end;

   --  Type keywords
   Assert (Kind_Of ("A: continuous.") = Attr_Continuous, "kw: continuous");
   Assert (Kind_Of ("A: ignore.")     = Attr_Ignore,     "kw: ignore");
   Assert (Kind_Of ("A: date.")       = Attr_Date,       "kw: date");
   Assert (Kind_Of ("A: time.")       = Attr_Time,       "kw: time");
   Assert (Kind_Of ("A: timestamp.")  = Attr_Timestamp,  "kw: timestamp");
   Assert (Kind_Of ("A: label.")      = Attr_Label,      "kw: label");
   Assert (Kind_Of ("A: Discrete 5.") = Attr_Discrete_N, "kw: Discrete 5");
   Assert (Kind_Of ("A: CONTINUOUS.") = Attr_Continuous, "kw: case-insens");
   Assert (Kind_Of ("A: x, y.")       = Attr_Value_List, "kw: value list");

   --  Computed attribute
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "A: continuous." & LF & "R := A / B." & LF & "T: y,n.",
         "t.names");
   begin
      Assert (Natural (S.Attributes.Length) = 3, "computed: 3 attributes");
      Assert (Attr (S, 2).Kind = Attr_Computed, "computed: kind");
      Assert (To_String (Attr (S, 2).Name) = "R", "computed: name");
      Assert (Expected_Fields (S) = 2, "computed: excluded from fields");
   end;

   --  Include/exclude
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "attributes excluded: A, B." & LF & "T: y,n.", "t.names");
   begin
      Assert (S.Has_Include_Exclude, "excl: flag set");
      Assert (Natural (S.Attributes.Length) = 1, "excl: no attribute created");
   end;

   --  Decimal inside a value
   declare
      S : constant Names_Schema := Parse_Names
        ("T." & LF & "V: 1.5, 2.5." & LF & "T: y,n.", "t.names");
   begin
      Assert (Val (Attr (S, 1), 1) = "1.5" and then Val (Attr (S, 1), 2) = "2.5",
              "decimal: values");
   end;

   --  Errors
   Assert (Has (Error_Of ("T." & LF & "Age continuous." & LF & "T: y,n."),
                "line 2"), "err: missing colon names line 2");
   Assert (Has (Error_Of ("T." & LF & "V:." & LF & "T: y,n."), "empty"),
           "err: empty value list");
   Assert (Has (Error_Of ("T." & LF & "T: y,n"), "line"),
           "err: unterminated final declaration");
   Assert (Has (Error_Of ("Outt." & LF & "Out: y,n."),
                "target attribute ""Outt"" is not declared"),
           "err: undeclared target");
   Assert (Has (Error_Of ("Outt." & LF & "Out: y,n."), "t.names"),
           "err: message names the source");

   --  R11: the message ends with the offending declaration's text.
   Assert (Error_Of ("T." & LF & "Age continuous." & LF & "T: y,n.")
           = "C5: ""t.names"", line 2: expected ':' after attribute name: "
             & """Age continuous""",
           "err: offending text quoted");
   Assert (Error_Of ("T." & LF & "Age   | note" & LF & "  continuous." & LF
                     & "T: y,n.")
           = "C5: ""t.names"", line 2: expected ':' after attribute name: "
             & """Age continuous""",
           "err: offending text drops comments, collapses line breaks");
   Assert (Error_Of ("T." & LF & "T: y,n" & LF)
           = "C5: ""t.names"", line 2: unterminated declaration "
             & "(missing '.'): ""T: y,n""",
           "err: unterminated declaration quoted");
   Assert (Error_Of ("T." & LF & "V: alpha, beta, gamma, delta, epsilon, "
                     & "zeta, eta, theta,." & LF & "T: y,n.")
           = "C5: ""t.names"", line 2: empty value in list: "
             & """V: alpha, beta, gamma, delta, epsilon, z...""",
           "err: offending text cut to 40 with ...");
   Assert (Error_Of ("Outt." & LF & "Out: y,n.")
           = "C5: ""t.names"", line 1: target attribute ""Outt"" is not "
             & "declared: ""Outt""",
           "err: class line quoted");
   Assert (Error_Of ("| nothing but a comment" & LF)
           = "C5: ""t.names"", line 1: missing class line",
           "err: no declaration, no offending text");

   --  Split_Data_Line
   declare
      F : String_Vecs.Vector;
      function Fld (I : Positive) return String is (To_String (F.Element (I)));
      function N return Natural is (Natural (F.Length));
   begin
      Split_Data_Line ("1,abc, 2.5 ", F);
      Assert (N = 3 and then Fld (1) = "1" and then Fld (2) = "abc"
              and then Fld (3) = "2.5", "split: trim");
      Split_Data_Line ("a\,b,c\:d,e\.f", F);
      Assert (N = 3 and then Fld (1) = "a,b" and then Fld (2) = "c:d"
              and then Fld (3) = "e.f", "split: escapes");
      Split_Data_Line ("Mozilla/4\.0 (x; ""y""),z", F);
      Assert (N = 2 and then Fld (1) = "Mozilla/4.0 (x; ""y"")",
              "split: quote is ordinary");
      Split_Data_Line ("1,2,<=50K.", F);
      Assert (N = 3 and then Fld (3) = "<=50K", "split: trailing dot dropped");
      Split_Data_Line ("1,2,3.", F);
      Assert (N = 3 and then Fld (3) = "3", "split: trailing dot after digit");
      Split_Data_Line ("1,a\.", F);
      Assert (N = 2 and then Fld (2) = "a.", "split: escaped trailing dot kept");
      Split_Data_Line ("1,?,NULL" & CR, F);
      Assert (N = 3 and then Fld (3) = "NULL" and then Fld (2) = "?",
              "split: CR dropped");
      Split_Data_Line ("1,2 | comment", F);
      Assert (N = 2 and then Fld (2) = "2", "split: comment");
      Split_Data_Line ("   ", F);
      Assert (N = 0, "split: blank line");
      Split_Data_Line ("| only", F);
      Assert (N = 0, "split: comment-only line");
      Split_Data_Line ("a,,b", F);
      Assert (N = 3 and then Fld (2) = "", "split: empty middle");
      Split_Data_Line ("a,", F);
      Assert (N = 2 and then Fld (2) = "", "split: empty last");
      Split_Data_Line ("1,2. | c", F);
      Assert (N = 2 and then Fld (2) = "2", "split: dot before comment");
   end;

   --  Classic-Mac names text: a lone CR ends a line (and a comment); a CRLF
   --  counts as one line end.
   declare
      S : constant Names_Schema :=
        Parse_Names ("T. | c" & CR & "A: continuous. | c" & CR & "T: y,n.", "t.names");
   begin
      Assert (Natural (S.Attributes.Length) = 2, "names: CR-only lines");
      Assert (Has (Error_Of ("T." & CR & LF & "A continuous." & CR & "T: y,n."),
                   "line 2:"),
              "names: CRLF then CR line numbers");
   end;

   --  A data line longer than the 8 MB main stack (12 MB): built on the heap,
   --  as Load_Data passes a slice of the heap-held file.  Split_Data_Line's
   --  working buffer used to live on the stack and raised Storage_Error.
   declare
      Big    : constant := 12_000_000;
      Width  : constant := 1_000;            --  one field + its comma
      Line   : GNAT.Strings.String_Access := new String (1 .. Big);
      F      : String_Vecs.Vector;
   begin
      --  Many fields: Big / Width fields of Width - 1 'x' characters each.
      for I in Line'Range loop
         Line (I) := (if I mod Width = 0 then ',' else 'x');
      end loop;
      Split_Data_Line (Line.all, F);
      Assert (Natural (F.Length) = Big / Width + 1
              and then Length (F.Element (1)) = Width - 1
              and then Length (F.Element (Big / Width)) = Width - 1
              and then Length (F.Last_Element) = 0,
              "split: 12 MB line of many fields");
      --  One field the whole line long, an escaped trailing dot kept.
      for I in Line'Range loop
         Line (I) := 'y';
      end loop;
      Line (Big - 1) := '\';
      Line (Big) := '.';
      Split_Data_Line (Line.all, F);
      Assert (Natural (F.Length) = 1
              and then Length (F.Element (1)) = Big - 1
              and then Element (F.Element (1), Big - 1) = '.',
              "split: 12 MB single field");
      --  A short line after the long ones still splits normally.
      Split_Data_Line ("p,q", F);
      Assert (Natural (F.Length) = 2 and then To_String (F.Element (2)) = "q",
              "split: short line after long ones");
      GNAT.Strings.Free (Line);
   end;

   Report_And_Exit;
end C5_Syntax_Tests;
