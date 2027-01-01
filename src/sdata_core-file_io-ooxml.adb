--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Containers.Vectors;
with Ada.Exceptions;
with Ada.Strings.Fixed;       use Ada.Strings.Fixed;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with SData_Core.IO;                use SData_Core.IO;
with SData_Core.Table;             use SData_Core.Table;
with SData_Core.Values;            use SData_Core.Values;
with GNAT.OS_Lib;
with Zip;
with UnZip;
with Zip.Create;
with DOM.Core;
with DOM.Core.Nodes;
with DOM.Core.Elements;
with DOM.Core.Documents;
with Input_Sources.File;
with SData_Core.Config;
with SData_Core.File_IO.Helpers;   use SData_Core.File_IO.Helpers;
with SData_Core.File_IO.ODF;

package body SData_Core.File_IO.OOXML is

   --  DOM traversal note: XML-Ada does not include an XPath engine.  All element
   --  lookups use Get_Elements_By_Tag_Name / Get_Elements_By_Tag_Name_NS and
   --  attribute accessors from DOM.Core.Elements.

   procedure Parse_OOXML (File_Name      : String;
                          Sheet_Name     : String  := "";
                          Skip_Rows      : Natural := 0;
                          Max_Rows       : Natural := 0;
                          Declared_Types : String  := "";
                          Missing_Tokens : String  := "";
                          Column_Prefix  : String  := "COL") is
      use DOM.Core;
      use DOM.Core.Nodes;
      use DOM.Core.Elements;

      Temp_Shared   : constant String := File_Name & ".sharedStrings.xml";
      Temp_Sheet    : constant String := File_Name & ".sheet.xml";
      Temp_Workbook : constant String := File_Name & ".workbook.xml";
      Temp_Rels     : constant String := File_Name & ".workbook.rels.xml";

      package String_Vectors is new Ada.Containers.Vectors
         (Index_Type   => Natural,
          Element_Type => Unbounded_String);
      Shared_Strings : String_Vectors.Vector;

      --  ADR-084 / ADR-0027: /TYPES= declarations, parsed once per call.
      Declared_List : Declared_Vecs.Vector;

      --  ADR-0026 (amended): /MISSING= declared tokens, parsed once per
      --  call.  Missing_Match_Count is incremented only at the real
      --  per-cell load site (Col_Name /= ""), mirroring Coercion_Warn_Count
      --  below -- see Get_Cell_Value's Check_Missing parameter.
      Missing_Tokens_Vec  : Missing_Token_Vecs.Vector;
      Missing_Match_Count : Natural := 0;

      --  ADR-0020 parity (ADR-0027, "Warning parity"): same counter, same
      --  cap, same wording as the CSV reader, so the documented rule is one
      --  rule across all three formats rather than a CSV rule plus a
      --  spreadsheet carve-out.
      Coercion_Warn_Count : Natural := 0;
      Coercion_Warn_Cap   : constant := 10;
      Q : constant Character := '"';

      function Find_Sheet_XML_Path (Zip_Info : Zip.Zip_Info) return String is
         WB_Reader : Secure_Reader;
         WB_Input  : Input_Sources.File.File_Input;
         WB_Doc    : DOM.Core.Document;
         Sheets    : Node_List;
         Found_RId : Unbounded_String := Null_Unbounded_String;
         Success   : Boolean;
      begin
         begin
            UnZip.Extract (from => Zip_Info, what => "xl/workbook.xml",
                           rename => Temp_Workbook);
         exception
            when Zip.Entry_name_not_found =>
               return "xl/worksheets/sheet1.xml";
         end;

         Input_Sources.File.Open (Temp_Workbook, WB_Input);
         Parse (WB_Reader, WB_Input);
         WB_Doc := Get_Tree (WB_Reader);
         Input_Sources.File.Close (WB_Input);
         Sheets := DOM.Core.Documents.Get_Elements_By_Tag_Name
            (WB_Doc, "sheet");

         if Sheet_Name = "" then
            if Length (Sheets) > 0 then
               Found_RId := To_Unbounded_String (
                  Get_Attribute (DOM.Core.Element (Item (Sheets, 0)), "r:id"));
            end if;
         else
            for I in 0 .. Length (Sheets) - 1 loop
               if Get_Attribute (DOM.Core.Element (Item (Sheets, I)), "name")
                  = Sheet_Name
               then
                  Found_RId := To_Unbounded_String (
                     Get_Attribute (DOM.Core.Element (Item (Sheets, I)), "r:id"));
                  exit;
               end if;
            end loop;
         end if;

         Free (Sheets);
         Free (WB_Reader);
         GNAT.OS_Lib.Delete_File (Temp_Workbook, Success);

         if Length (Found_RId) = 0 then
            return "xl/worksheets/sheet1.xml";
         end if;

         declare
            RL_Reader : Secure_Reader;
            RL_Input  : Input_Sources.File.File_Input;
            RL_Doc    : DOM.Core.Document;
            RL_List   : Node_List;
            Found_Tgt : Unbounded_String := Null_Unbounded_String;
         begin
            begin
               UnZip.Extract (from => Zip_Info,
                              what => "xl/_rels/workbook.xml.rels",
                              rename => Temp_Rels);
            exception
               when Zip.Entry_name_not_found =>
                  return "xl/worksheets/sheet1.xml";
            end;

            Input_Sources.File.Open (Temp_Rels, RL_Input);
            Parse (RL_Reader, RL_Input);
            RL_Doc := Get_Tree (RL_Reader);
            Input_Sources.File.Close (RL_Input);
            RL_List := DOM.Core.Documents.Get_Elements_By_Tag_Name
               (RL_Doc, "Relationship");

            for I in 0 .. Length (RL_List) - 1 loop
               if Get_Attribute (DOM.Core.Element (Item (RL_List, I)), "Id")
                  = To_String (Found_RId)
               then
                  Found_Tgt := To_Unbounded_String (
                     Get_Attribute (DOM.Core.Element (Item (RL_List, I)),
                                    "Target"));
                  exit;
               end if;
            end loop;

            Free (RL_List);
            Free (RL_Reader);
            GNAT.OS_Lib.Delete_File (Temp_Rels, Success);

            if Length (Found_Tgt) = 0 then
               return "xl/worksheets/sheet1.xml";
            end if;
            --  ADR-0017: a relationship Target is either relative (resolve
            --  against "xl/", the folder containing workbook.xml.rels's own
            --  part) or absolute (leading '/' = already a complete
            --  package-root path per OPC/ECMA-376 Part 2 -- must be used
            --  as-is, not have "xl/" prepended a second time). openpyxl
            --  emits the absolute form for the worksheet relationship.
            --  Deliberately out of scope: normalizing ".." segments that
            --  could in principle appear in a *relative* Target -- no known
            --  writer emits that form, so it stays unreproduced and unfixed
            --  (see ADR-0017's Alternatives Rejected).
            declare
               Tgt : constant String := To_String (Found_Tgt);
            begin
               if Tgt'Length > 0 and then Tgt (Tgt'First) = '/' then
                  return Tgt (Tgt'First + 1 .. Tgt'Last);
               else
                  return "xl/" & Tgt;
               end if;
            end;
         end;
      end Find_Sheet_XML_Path;

      procedure Load_Shared_Strings (Zip_Info : Zip.Zip_Info) is
         Reader   : Secure_Reader;
         Input    : Input_Sources.File.File_Input;
         Doc      : DOM.Core.Document;
         SI_Nodes, T_Nodes : Node_List;
         Success  : Boolean;
      begin
         begin
            UnZip.Extract (from => Zip_Info,
                           what => "xl/sharedStrings.xml",
                           rename => Temp_Shared);
         exception
            when Zip.Entry_name_not_found =>
               return; -- sharedStrings.xml is optional in OOXML
         end;

         Input_Sources.File.Open (Temp_Shared, Input);
         Parse (Reader, Input);
         Doc := Get_Tree (Reader);
         Input_Sources.File.Close (Input);

         SI_Nodes := DOM.Core.Documents.Get_Elements_By_Tag_Name (Doc, "si");
         for I in 0 .. Length (SI_Nodes) - 1 loop
            T_Nodes := Get_Elements_By_Tag_Name
               (DOM.Core.Element (Item (SI_Nodes, I)), "t");
            if Length (T_Nodes) > 0 then
               Shared_Strings.Append
                  (To_Unbounded_String (Get_Text (Item (T_Nodes, 0))));
            else
               Shared_Strings.Append (Null_Unbounded_String);
            end if;
            Free (T_Nodes);
         end loop;

         Free (SI_Nodes);
         Free (Reader);
         GNAT.OS_Lib.Delete_File (Temp_Shared, Success);
      exception
         when E : others =>
            Put_Line_Error
               ("Warning: OOXML shared strings failed to load; " &
                "string cells will be missing: " &
                Ada.Exceptions.Exception_Message (E));
      end Load_Shared_Strings;

      procedure Load_Sheet (Zip_Info : Zip.Zip_Info; Sheet_XML_Path : String) is
         Reader  : Secure_Reader;
         Input   : Input_Sources.File.File_Input;
         Doc     : DOM.Core.Document;
         Rows    : Node_List;
         Success : Boolean;

         --  Col_Name/Row_No are supplied only by the DATA-LOADING call site,
         --  so schema inference never warns (inference is not a coercion).
         function Get_Cell_Value
            (Cell_Node   : Node;
             Target_Type : Column_Type := Col_Numeric;
             Col_Name    : String      := "";
             Row_No      : Natural     := 0;
             --  Coercion is OPT-IN, and only the data-loading call site opts
             --  in.  The schema-inference probe and (OOXML) the header
             --  collector call this to ask what a cell NATURALLY is; if a
             --  string cell were parsed as a number for them, inference would
             --  never see Val_String and a text column would come out numeric.
             --  Defaulting to False keeps every non-loading caller on exactly
             --  its pre-existing behavior.
             Coerce_To_Target : Boolean := False;
             --  ADR-0026 (amended): a declared-missing check is a DIFFERENT
             --  opt-in from Coerce_To_Target -- the row-1 schema probe wants
             --  it (so a declared token never forces a column to character)
             --  even though it does NOT want coercion. Collect_OOXML_Headers
             --  (the header-name collector, below) is the one caller in
             --  either reader that MUST NOT see this: it reads the HEADER
             --  row, and a header cell whose text happens to equal a
             --  declared token would otherwise be silently replaced with a
             --  synthetic "COLn" name (systems-designer finding B-1). It is
             --  therefore left on this False default; every other caller in
             --  both readers passes True.
             Check_Missing    : Boolean := False) return Value
         is
            --  ADR-0027 ("Get_Cell_Value honors Target_Type on its
            --  string-producing paths"): ONE place decides what a string
            --  cell becomes, shared by all three string-producing paths
            --  below (shared string, "str", and inlineStr).  Writing the
            --  Target_Type check at each of the three returns instead would
            --  rebuild, at triple width, exactly the divergence ADR-0026 was
            --  created to stop.
            function As_Typed (S : String) return Value is
               Inf : constant Value := Detect_Inf (S);
            begin
               --  Inf is resolved INSIDE this dispatch.  The callers used to
               --  test Detect_Inf and return before reaching here, which
               --  ignored Target_Type: an "Inf" cell in a column declared
               --  CHARACTER became numeric infinity in a Col_String column,
               --  raised in Coerce_Value, and was dropped by the generic
               --  handler with an uncapped legacy warning.
               if Target_Type = Col_String then
                  return (Kind => Val_String, Str_Val => To_Unbounded_String (S));
               end if;
               if Inf.Kind /= Val_Missing then return Inf; end if;
               --  ADR-0026 (amended): a declared MISSING= token is expected,
               --  not an anomaly -- checked before the Real'Value attempt
               --  below, so a match never emits a coercion warning, exactly
               --  like CSV's own per-row load. Check_Missing is False only
               --  for Collect_OOXML_Headers (see the parameter comment
               --  above) and True everywhere else, per systems-designer
               --  finding B-1.
               if Check_Missing
                  and then Is_Declared_Missing (Missing_Tokens_Vec, S)
               then
                  if Col_Name /= "" then
                     Missing_Match_Count := Missing_Match_Count + 1;
                  end if;
                  return (Kind => Val_Missing);
               end if;
               if Coerce_To_Target
                  and then (Target_Type = Col_Numeric
                            or else Target_Type = Col_Integer)
               then
                  begin
                     return (Kind => Val_Numeric, Num_Val => Real'Value (S));
                  exception
                     when Constraint_Error =>
                        if Col_Name /= "" then
                           Coercion_Warn_Count := Coercion_Warn_Count + 1;
                           if Coercion_Warn_Count <= Coercion_Warn_Cap then
                              SData_Core.IO.Put_Line_Error
                                 ("Warning: " & Q & File_Name & Q &
                                  ", data row" & Natural'Image (Row_No) &
                                  ", column " & Q & Col_Name & Q &
                                  ": non-numeric value " & Q & S & Q &
                                  " in " &
                                  (if Target_Type = Col_Integer
                                   then "integer" else "numeric") &
                                  " column -- stored as missing");
                           end if;
                        end if;
                        return (Kind => Val_Missing);
                  end;
               end if;
               return (Kind => Val_String, Str_Val => To_Unbounded_String (S));
            end As_Typed;

            T_Attr  : constant String :=
               Get_Attribute (DOM.Core.Element (Cell_Node), "t");
            V_List  : Node_List :=
               Get_Elements_By_Tag_Name (DOM.Core.Element (Cell_Node), "v");
            IS_List : Node_List :=
               Get_Elements_By_Tag_Name (DOM.Core.Element (Cell_Node), "is");
         begin
            if Length (V_List) > 0 then
               declare
                  Val_Str : constant String := Get_Text (Item (V_List, 0));
               begin
                  Free (V_List); Free (IS_List);
                  if T_Attr = "s" then
                     declare
                        Idx : constant Natural := Natural'Value (Val_Str);
                     begin
                        if Idx < Natural (Shared_Strings.Length) then
                           declare
                              S : constant String :=
                                 To_String (Shared_Strings.Element (Idx));
                           begin
                              return As_Typed (S);
                           end;
                        end if;
                     end;
                  elsif T_Attr = "str" then
                     return As_Typed (Val_Str);
                  elsif Target_Type = Col_String then
                     --  Numeric cell destined for a '$' (character) column:
                     --  store its raw text rather than dropping it.
                     return (Kind    => Val_String,
                             Str_Val => To_Unbounded_String (Val_Str));
                  else
                     begin
                        return (Kind    => Val_Numeric,
                                Num_Val => Real'Value (Val_Str));
                     exception
                        when Constraint_Error => null;
                     end;
                  end if;
               end;
            elsif Length (IS_List) > 0 then
               declare
                  T_Nodes : Node_List := Get_Elements_By_Tag_Name
                     (DOM.Core.Element (Item (IS_List, 0)), "t");
               begin
                  if Length (T_Nodes) > 0 then
                     declare
                        S : constant String := Get_Text (Item (T_Nodes, 0));
                     begin
                        Free (T_Nodes); Free (V_List); Free (IS_List);
                        return As_Typed (S);
                     end;
                  end if;
                  Free (T_Nodes);
               end;
            end if;
            Free (V_List); Free (IS_List);
            return (Kind => Val_Missing);
         end Get_Cell_Value;

         --  F37 (2026-10-19 stress test): OOXML omits blank cells, so a
         --  cell's position is given by its r="B3" reference, not by its
         --  ordinal among the row's <c> elements.  Returns the 1-based
         --  column from the reference, or Prev + 1 when r is absent or
         --  malformed (hand-rolled writers that omit r).
         function Cell_Col_Index
            (Cell : DOM.Core.Node;
             Prev : Natural) return Positive is
            Ref     : constant String :=
               Get_Attribute (DOM.Core.Element (Cell), "r");
            Col     : Natural := 0;
            Letters : Natural := 0;
         begin
            for Ch of Ref loop
               exit when Ch not in 'A' .. 'Z' and then Ch not in 'a' .. 'z';
               Letters := Letters + 1;
               exit when Letters > 3;
               Col := Col * 26
                  + (if Ch in 'a' .. 'z'
                     then Character'Pos (Ch) - Character'Pos ('a') + 1
                     else Character'Pos (Ch) - Character'Pos ('A') + 1);
            end loop;
            if Letters = 0 or else Letters > 3 then
               return Prev + 1;
            end if;
            return Col;
         end Cell_Col_Index;

         procedure Collect_OOXML_Headers
            (Row0         : DOM.Core.Node;
             Col_Name_Vec : in out Name_Vecs.Vector) is
            Cells : DOM.Core.Node_List :=
               Get_Elements_By_Tag_Name (DOM.Core.Element (Row0), "c");
            Prev_Col : Natural := 0;
         begin
            for I in 0 .. Length (Cells) - 1 loop
               declare
                  C   : constant Positive :=
                     Cell_Col_Index (Item (Cells, I), Prev_Col);
               begin
                  --  Blank header cells keep their position: pad with <prefix>n (ADR-0032).
                  while Natural (Col_Name_Vec.Length) < C - 1 loop
                     declare
                        Pad : constant String := Column_Prefix & Trim
                           (Integer (Natural (Col_Name_Vec.Length) + 1)'Img,
                            Ada.Strings.Both);
                     begin
                        Col_Name_Vec.Append (To_Unbounded_String (Pad));
                     end;
                  end loop;
                  if C > Natural (Col_Name_Vec.Length) then
                     declare
                        V   : constant Value  :=
                           Get_Cell_Value (Item (Cells, I));
                        Idx : constant String :=
                           Trim (Integer (C)'Img, Ada.Strings.Both);
                        Nam : constant String :=
                           (if V.Kind = Val_String
                            then SData_Core.Values.To_String (V)
                            else Column_Prefix & Idx);
                     begin
                        Col_Name_Vec.Append
                           (To_Unbounded_String (Safe_Name (Nam, Column_Prefix & Idx)));
                     end;
                  end if;
                  Prev_Col := C;
               end;
            end loop;
            Free (Cells);
         end Collect_OOXML_Headers;

         procedure Infer_And_Create_OOXML_Schema
            (Col_Name_Vec : Name_Vecs.Vector;
             Row1_Present : Boolean;
             Row1         : DOM.Core.Node;
             Final_Names  : out Name_Vecs.Vector) is
            N         : constant Natural := Natural (Col_Name_Vec.Length);
            Col_Types : Column_Type_Array (1 .. N) := (others => Col_Numeric);
            --  ADR-0027 ("A lock array in ODF and OOXML"): OOXML had no
            --  equivalent of CSV's Col_Determined.
            Col_Locked : Lock_Array (1 .. N) := (others => False);
            Seen      : Name_Sets.Set;
         begin
            Apply_Name_Suffix_Types (Col_Name_Vec, Col_Types);
            Apply_Declared_Types
               (Declared_List, Col_Name_Vec, Col_Types, Col_Locked, File_Name);
            if Row1_Present then
               declare
                  Data_Cells : DOM.Core.Node_List :=
                     Get_Elements_By_Tag_Name (DOM.Core.Element (Row1), "c");
                  Col_Idx : Natural := 0;
               begin
                  for J in 0 .. Length (Data_Cells) - 1 loop
                     Col_Idx := Cell_Col_Index (Item (Data_Cells, J), Col_Idx);
                     exit when Col_Idx > N;
                     if not Col_Locked (Col_Idx)
                        and then Col_Types (Col_Idx) /= Col_Integer
                        and then Get_Cell_Value
                                    (Item (Data_Cells, J),
                                     Check_Missing => True).Kind
                                 = Val_String
                     then
                        Col_Types (Col_Idx) := Col_String;
                     end if;
                  end loop;
                  Free (Data_Cells);
               end;
            end if;
            for I in 1 .. N loop
               declare
                  Raw_Name   : constant String := To_String (Col_Name_Vec (I));
                  --  ADR-084: the one shared naming rule (Final_Column_Name).
                  Final_Name : constant String :=
                     Final_Column_Name (Raw_Name, Col_Types (I));
               begin
                  Warn_If_Duplicate_Name (File_Name, Final_Name, Seen);
                  Add_Column (Final_Name, Col_Types (I));
                  Final_Names.Append (To_Unbounded_String (Final_Name));
               end;
            end loop;
         end Infer_And_Create_OOXML_Schema;

         procedure Load_OOXML_Data_Rows
            (Rows      : DOM.Core.Node_List;
             Col_Names : Name_Vecs.Vector) is
            Rows_To_Skip : Natural := Skip_Rows;
            Rows_Written : Natural := 0;
            N_Cols       : constant Natural := Natural (Col_Names.Length);
         begin
            for I in 1 .. Length (Rows) - 1 loop
               exit when Max_Rows > 0 and then Rows_Written >= Max_Rows;
               if Rows_To_Skip > 0 then
                  Rows_To_Skip := Rows_To_Skip - 1;
               else
                  Rows_Written := Rows_Written + 1;
                  Add_Row;
                  SData_Core.IO.Show_Progress ("USE", Rows_Written);
                  declare
                     Cells : DOM.Core.Node_List :=
                        Get_Elements_By_Tag_Name
                           (DOM.Core.Element (Item (Rows, I)), "c");
                     Prev_Col : Natural := 0;
                  begin
                     for J in 0 .. Length (Cells) - 1 loop
                        Prev_Col := Cell_Col_Index (Item (Cells, J), Prev_Col);
                        if Prev_Col <= N_Cols then
                           declare
                              --  ADR-0018 amendment: look up by the
                              --  RAW per-cell-position decorated name
                              --  (Col_Names, one entry per original header
                              --  column, duplicates included), not by
                              --  Table's physical (deduplicated) column
                              --  position -- Set_Value below resolves
                              --  duplicates to the one physical column by
                              --  NAME, matching CSV's Set_Value_Upper
                              --  mechanism, so the LAST cell with a given
                              --  name is genuinely the one whose value
                              --  survives, and no trailing column is
                              --  silently dropped just because an earlier
                              --  duplicate shrank the physical column count.
                              Col_Name : constant String :=
                                 To_String (Col_Names (Prev_Col));
                              V : constant Value :=
                                 Get_Cell_Value
                                    (Item (Cells, J),
                                     Get_Column_Type (Col_Name),
                                     Col_Name => Col_Name,
                                     Row_No   => Rows_Written,
                                     Coerce_To_Target => True,
                                     Check_Missing    => True);
                           begin
                              if V.Kind = Val_Numeric
                                 and then Get_Column_Type (Col_Name)
                                    = Col_Integer
                                 and then V.Num_Val
                                    /= Real'Truncation (V.Num_Val)
                              then
                                 Put_Line_Error
                                    ("Warning: OOXML import, row" &
                                     Row_Count'Image &
                                     ", column """ &
                                     Col_Name &
                                     """: non-integer value truncated");
                              end if;
                              if V.Kind /= Val_Missing then
                                 Set_Value (Row_Count, Col_Name, V);
                              end if;
                           exception
                              when E : others =>
                                 Put_Line_Error
                                    ("Warning: OOXML import skipped cell at row" &
                                     Row_Count'Image &
                                     ", column """ &
                                     Col_Name & """: " &
                                     Ada.Exceptions.Exception_Message (E));
                           end;
                        end if;
                     end loop;
                     Free (Cells);
                  end;
               end if;
            end loop;
            --  ADR-0020's suppression summary, in CSV's own words
            --  (ADR-0027, "Warning parity").
            if Coercion_Warn_Count > Coercion_Warn_Cap then
               SData_Core.IO.Put_Line_Error
                  ("Warning: " & Q & File_Name & Q & ":" &
                   Natural'Image (Coercion_Warn_Count - Coercion_Warn_Cap) &
                   " additional non-numeric-value warning(s) suppressed (" &
                   Trim (Natural'Image (Coercion_Warn_Cap), Ada.Strings.Left) &
                   " shown," & Natural'Image (Coercion_Warn_Count) & " total)");
            end if;
            --  ADR-0026 (amended): one summary line if any value matched a
            --  declared MISSING= token, in CSV's own words -- not a
            --  per-value warning (a declared token is expected, not an
            --  anomaly), but not silent either.
            if Missing_Match_Count > 0 then
               SData_Core.IO.Put_Line_Error
                  ("Note: " & Q & File_Name & Q & ":" &
                   Natural'Image (Missing_Match_Count) &
                   " value(s) matched a declared MISSING token");
            end if;
         end Load_OOXML_Data_Rows;

      begin
         UnZip.Extract (from => Zip_Info, what => Sheet_XML_Path,
                        rename => Temp_Sheet);

         if Has_Formulas_XML (Temp_Sheet, Is_ODF => False) then
            declare
               Converted : constant String :=
                  Convert_Via_LibreOffice (File_Name, SData_Core.Config.OOXML);
               OK : Boolean;
            begin
               if Converted /= "" then
                  GNAT.OS_Lib.Delete_File (Temp_Sheet, OK);
                  Free (Reader);
                  SData_Core.File_IO.ODF.Parse_ODF (Converted);
                  GNAT.OS_Lib.Delete_File (Converted, OK);
                  return;
               end if;
               Put_Line_Error
                  ("Warning: formula cells found in XLSX file but LibreOffice " &
                   "is not available; using cached values.");
            end;
         end if;

         Input_Sources.File.Open (Temp_Sheet, Input);
         Parse (Reader, Input);
         Doc := Get_Tree (Reader);
         Input_Sources.File.Close (Input);

         declare
            Merged : DOM.Core.Node_List :=
               DOM.Core.Documents.Get_Elements_By_Tag_Name (Doc, "mergeCells");
         begin
            if Length (Merged) > 0 then
               Free (Merged);
               Free (Reader);
               raise SData_Core.Script_Error
                  with "XLSX file contains merged cells, which are not supported.";
            end if;
            Free (Merged);
         end;

         Rows := DOM.Core.Documents.Get_Elements_By_Tag_Name (Doc, "row");
         Clear;

         if Length (Rows) > 0 then
            declare
               Col_Name_Vec : Name_Vecs.Vector;
               Final_Names  : Name_Vecs.Vector;
            begin
               Collect_OOXML_Headers (Item (Rows, 0), Col_Name_Vec);
               Infer_And_Create_OOXML_Schema
                  (Col_Name_Vec,
                   Row1_Present => Length (Rows) > 1,
                   Row1         => Item (Rows, 1),
                   Final_Names  => Final_Names);
               Load_OOXML_Data_Rows (Rows, Col_Names => Final_Names);
            end;
         end if;

         Free (Rows);
         Free (Reader);
         GNAT.OS_Lib.Delete_File (Temp_Sheet, Success);
      exception
         when others =>
            Free (Reader);
            raise;
      end Load_Sheet;

      Zip_Info : Zip.Zip_Info;
   begin
      Parse_Declared_Types (Declared_Types, Declared_List);
      Parse_Missing_Tokens (Missing_Tokens, Missing_Tokens_Vec);
      Zip.Load (Zip_Info, File_Name);
      Load_Shared_Strings (Zip_Info);
      declare
         Sheet_Path : constant String := Find_Sheet_XML_Path (Zip_Info);
      begin
         Load_Sheet (Zip_Info, Sheet_Path);
      end;
   exception
      when E : others =>
         declare OK : Boolean; begin
            if GNAT.OS_Lib.Is_Regular_File (Temp_Shared) then
               GNAT.OS_Lib.Delete_File (Temp_Shared, OK);
            end if;
            if GNAT.OS_Lib.Is_Regular_File (Temp_Sheet) then
               GNAT.OS_Lib.Delete_File (Temp_Sheet, OK);
            end if;
            if GNAT.OS_Lib.Is_Regular_File (Temp_Workbook) then
               GNAT.OS_Lib.Delete_File (Temp_Workbook, OK);
            end if;
            if GNAT.OS_Lib.Is_Regular_File (Temp_Rels) then
               GNAT.OS_Lib.Delete_File (Temp_Rels, OK);
            end if;
         end;
         raise SData_Core.Script_Error with
            "Failed to parse OOXML file """ & File_Name & """: " &
            Ada.Exceptions.Exception_Message (E);
   end Parse_OOXML;

   -----------------
   -- Write_OOXML --
   -----------------
   --  F10: a <t> whose text begins or ends with whitespace needs
   --  xml:space="preserve", or a consumer is free to trim it.
   function T_Open (S : String) return String is
      function Is_WS (C : Character) return Boolean is
        (C = ' ' or else C = ASCII.HT or else C = ASCII.LF or else C = ASCII.CR);
   begin
      if S'Length > 0 and then (Is_WS (S (S'First)) or else Is_WS (S (S'Last))) then
         return "<t xml:space=""preserve"">";
      end if;
      return "<t>";
   end T_Open;

   procedure Write_OOXML (File_Name     : String; Sheet_Name : String := "Sheet1";
                          Decimals      : Integer := -1;
                          Missing_Token : String  := "";
                          View          : SData_Core.Table.Table_View :=
                             SData_Core.Table.Default_View) is
      use Zip.Create;
      Info          : Zip_Create_Info;
      Z_File_Stream : aliased Zip_File_Stream;
      N             : constant Natural := Column_Count (View);
      Sname         : constant String  :=
         (if Sheet_Name = "" then "Sheet1" else Sheet_Name);
   begin
      if N = 0 then return; end if;
      Check_Sheet_Limits ("XLSX", N, Logical_Row_Count (View));
      Reset_Dropped_Controls;

      Create_Archive (Info, Z_File_Stream'Unchecked_Access, File_Name);

      declare
         Styles_Override : constant String :=
            (if Decimals >= 0
             then "<Override PartName=""/xl/styles.xml"" " &
                  "ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml""/>"
             else "");
      begin
         Add_String (Info,
            "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
            "<Types xmlns=""http://schemas.openxmlformats.org/package/2006/content-types"">" &
            "<Default Extension=""rels"" ContentType=""application/vnd.openxmlformats-package.relationships+xml""/>" &
            "<Default Extension=""xml"" ContentType=""application/xml""/>" &
            "<Override PartName=""/xl/workbook.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml""/>" &
            "<Override PartName=""/xl/worksheets/sheet1.xml"" ContentType=""application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml""/>" &
            Styles_Override &
            "</Types>",
            "[Content_Types].xml");
      end;

      Add_String (Info,
         "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
         "<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">" &
         "<Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument"" Target=""xl/workbook.xml""/>" &
         "</Relationships>",
         "_rels/.rels");

      Add_String (Info,
         "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
         "<workbook xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"" xmlns:r=""http://schemas.openxmlformats.org/officeDocument/2006/relationships"">" &
         "<sheets><sheet name=""" & Escape_XML (Sname) &
         """ sheetId=""1"" r:id=""rId1""/></sheets>" &
         "</workbook>",
         "xl/workbook.xml");

      declare
         Styles_Rel : constant String :=
            (if Decimals >= 0
             then "<Relationship Id=""rId2"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles"" Target=""styles.xml""/>"
             else "");
      begin
         Add_String (Info,
            "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
            "<Relationships xmlns=""http://schemas.openxmlformats.org/package/2006/relationships"">" &
            "<Relationship Id=""rId1"" Type=""http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet"" Target=""worksheets/sheet1.xml""/>" &
            Styles_Rel &
            "</Relationships>",
            "xl/_rels/workbook.xml.rels");
      end;

      if Decimals >= 0 then
         declare
            Fmt_Code : constant String :=
               (if Decimals = 0 then "0"
                else "0." & (1 .. Decimals => '0'));
         begin
            Add_String (Info,
               "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
               "<styleSheet xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"">" &
               "<numFmts count=""1""><numFmt numFmtId=""164"" formatCode=""" & Fmt_Code & """/></numFmts>" &
               "<fonts count=""1""><font><sz val=""11""/><name val=""Calibri""/></font></fonts>" &
               "<fills count=""2""><fill><patternFill patternType=""none""/></fill>" &
               "<fill><patternFill patternType=""gray125""/></fill></fills>" &
               "<borders count=""1""><border><left/><right/><top/><bottom/><diagonal/></border></borders>" &
               "<cellStyleXfs count=""1""><xf numFmtId=""0"" fontId=""0"" fillId=""0"" borderId=""0""/></cellStyleXfs>" &
               "<cellXfs count=""2"">" &
               "<xf numFmtId=""0"" fontId=""0"" fillId=""0"" borderId=""0"" xfId=""0""/>" &
               "<xf numFmtId=""164"" fontId=""0"" fillId=""0"" borderId=""0"" xfId=""0"" applyNumberFormat=""1""/>" &
               "</cellXfs>" &
               "</styleSheet>",
               "xl/styles.xml");
         end;
      end if;

      declare
         S1 : Unbounded_String;
      begin
         Append (S1,
            "<?xml version=""1.0"" encoding=""UTF-8"" standalone=""yes""?>" &
            ASCII.LF);
         Append (S1,
            "<worksheet xmlns=""http://schemas.openxmlformats.org/spreadsheetml/2006/main"">" &
            ASCII.LF);
         Append (S1, "<sheetData>" & ASCII.LF);

         Append (S1, "<row r=""1"">");
         for C in 1 .. N loop
            declare
               Ref : constant String := Col_To_Letters (C) & "1";
               Val : constant String := Escape_XML (Column_Name (C, View));
            begin
               Append (S1,
                  "<c r=""" & Ref & """ t=""inlineStr""><is>" &
                  T_Open (Column_Name (C, View)) &
                  Val & "</t></is></c>");
            end;
         end loop;
         Append (S1, "</row>" & ASCII.LF);

         --  Iterate the logical (post-SELECT) view; identity when unfiltered.
         --  The sheet row reference uses the logical position L (consecutive
         --  1..N), while cell values are read from the physical row.
         for L in 1 .. Logical_Row_Count (View) loop
            SData_Core.IO.Show_Progress ("SAVE", L);
            Append (S1,
               "<row r=""" & Trim (Integer (L + 1)'Img, Ada.Strings.Both) &
               """>");
            for C in 1 .. N loop
               declare
                  R   : constant Positive := Logical_To_Physical (L, View);
                  Ref : constant String :=
                     Col_To_Letters (C) &
                     Trim (Integer (L + 1)'Img, Ada.Strings.Both);
                  V   : constant Value := Get_Value (R, Column_Name (C, View), View);
               begin
                  case V.Kind is
                     when Val_Numeric =>
                        if Is_Inf (V.Num_Val) then
                           declare
                              Img : constant String :=
                                 (if V.Num_Val > 0.0 then "Inf" else "-Inf");
                           begin
                              Append (S1,
                                 "<c r=""" & Ref &
                                 """ t=""inlineStr""><is><t>" &
                                 Img & "</t></is></c>");
                           end;
                        else
                           declare
                              Sattr : constant String :=
                                 (if Decimals >= 0 then " s=""1""" else "");
                           begin
                              Append (S1,
                                 "<c r=""" & Ref & """" & Sattr & "><v>" &
                                 SData_Core.Values.Image_Round_Trip (V.Num_Val) &
                                 "</v></c>");
                           end;
                        end if;
                     when Val_Integer =>
                        Append (S1,
                           "<c r=""" & Ref & """><v>" &
                           Trim (V.Int_Val'Img, Ada.Strings.Both) &
                           "</v></c>");
                     when Val_String =>
                        Append (S1,
                           "<c r=""" & Ref &
                           """ t=""inlineStr""><is>" &
                           T_Open (SData_Core.Values.To_String (V)) &
                           Escape_XML (SData_Core.Values.To_String (V)) &
                           "</t></is></c>");
                     when Val_Missing =>
                        --  sdata ADR-083 / sdata-core ADR-0026: write a
                        --  string cell for SAVE's write-side MISSING= token
                        --  when given (same rationale as the ODF/CSV
                        --  writers); no cell (today's behavior) when
                        --  Missing_Token is empty.
                        if Missing_Token /= "" then
                           Append (S1,
                              "<c r=""" & Ref &
                              """ t=""inlineStr""><is><t>" &
                              Escape_XML (Missing_Token) &
                              "</t></is></c>");
                        end if;
                  end case;
               end;
            end loop;
            Append (S1, "</row>" & ASCII.LF);
         end loop;
         SData_Core.IO.Show_Progress ("SAVE", Logical_Row_Count (View), Final => True);

         Append (S1, "</sheetData>" & ASCII.LF);
         Append (S1, "</worksheet>");
         Add_String (Info, S1, "xl/worksheets/sheet1.xml");
      end;

      Finish (Info);
      Report_Dropped_Controls ("XLSX");
   end Write_OOXML;

end SData_Core.File_IO.OOXML;