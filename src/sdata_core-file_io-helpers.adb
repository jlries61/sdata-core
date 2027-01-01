--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with Ada.Text_IO;
with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Strings.Fixed;       use Ada.Strings.Fixed;
with GNAT.OS_Lib;
with GNAT.Strings;            use GNAT.Strings;
with DOM.Core.Nodes;
with Input_Sources.Strings;
with Unicode.CES.Utf8;
with SData_Core.IO;
with SData_Core.CSV; use SData_Core.CSV;

package body SData_Core.File_IO.Helpers is

   ---------------------------------------------------------------------------
   --  ADR-0026 (amended): USE /MISSING= support, shared across all three
   --  readers.  Moved out of Parse_CSV, where this was private, unchanged in
   --  substance.
   ---------------------------------------------------------------------------

   procedure Parse_Missing_Tokens
      (Spec   : String;
       Tokens : out Missing_Token_Vecs.Vector)
   is
      Idx_Fields : SData_Core.CSV.Field_Vectors.Vector;
   begin
      if Spec'Length = 0 then
         return;
      end if;
      Split_Indices (Spec, ",", Idx_Fields);
      for FP of Idx_Fields loop
         declare
            Raw : constant String := Spec (FP.S .. FP.E);
            Tok : constant String :=
               Trim (CSV_Unquote (Raw), Ada.Strings.Both);
         begin
            if Tok'Length > 0 then
               Tokens.Append (To_Unbounded_String (Tok));
            end if;
         end;
      end loop;
   end Parse_Missing_Tokens;

   function Is_Declared_Missing
      (Tokens : Missing_Token_Vecs.Vector;
       F      : String) return Boolean
   is
   begin
      --  Per-cell call on the CSV load path: skip the container iterator
      --  (a controlled object with tasking-master finalisation) when no
      --  MISSING= tokens were declared, the common case.
      if Tokens.Is_Empty then
         return False;
      end if;
      for Tok of Tokens loop
         if F = To_String (Tok) then
            return True;
         end if;
      end loop;
      return False;
   end Is_Declared_Missing;

   --  F42 (2026-10-19 stress test): an integer (%) column used to be
   --  parsed through Real, so ids above 2**53 silently lost digits and
   --  values near the int64 limits overflowed on conversion.  A plain
   --  [+-]digits field is parsed exactly; anything else (decimals, E
   --  notation, out-of-range) falls through to the existing paths.
   function Try_Exact_Int (F : String; Result : out Int) return Boolean is
      T : constant String := Ada.Strings.Fixed.Trim (F, Ada.Strings.Both);
      B : Integer := T'First;
   begin
      Result := 0;
      if T'Length = 0 then
         return False;
      end if;
      if T (B) = '-' or else T (B) = '+' then
         B := B + 1;
      end if;
      if B > T'Last then
         return False;
      end if;
      for K in B .. T'Last loop
         if T (K) not in '0' .. '9' then
            return False;
         end if;
      end loop;
      Result := Int'Value (if T (T'First) = '+' then T (T'First + 1 .. T'Last) else T);
      return True;
   exception
      when Constraint_Error => return False;
   end Try_Exact_Int;

   function Range_Loss (F : String; Num : Real) return String is
      T : constant String := Trim (F, Ada.Strings.Both);
   begin
      if SData_Core.Values.Is_Inf (Num) then
         for C of T loop
            if C in 'A' .. 'Z' | 'a' .. 'z'
               and then C not in 'E' | 'e' | 'D' | 'd'
            then
               return "";   --  INF / INFINITY literal
            end if;
         end loop;
         return "overflows -- stored as Infinity";
      elsif Num = 0.0 then
         for C of T loop
            exit when C in 'E' | 'e' | 'D' | 'd';
            if C in '1' .. '9' then
               return "underflows -- stored as 0";
            end if;
         end loop;
      end if;
      return "";
   end Range_Loss;

   function UTF8_Prefix (S : String; Max : Natural) return String is
      E : Integer := S'First + Max - 1;
   begin
      if S'Length <= Max then
         return S;
      end if;
      while E >= S'First
         and then Character'Pos (S (E + 1)) in 16#80# .. 16#BF#
      loop
         E := E - 1;
      end loop;
      return S (S'First .. E);
   end UTF8_Prefix;

   ---------------------------------------------------------------------------
   --  ADR-084 / ADR-0027: USE /TYPES= support.
   ---------------------------------------------------------------------------

   function Strip_Type_Suffix (S : String) return String is
   begin
      if S'Length > 0
         and then (S (S'Last) = '$' or else S (S'Last) = '%')
      then
         return S (S'First .. S'Last - 1);
      end if;
      return S;
   end Strip_Type_Suffix;

   function Final_Column_Name (Base_Name : String; Col_Typ : Column_Type)
      return String
   is
      Bare : constant String := Strip_Type_Suffix (Base_Name);
   begin
      case Col_Typ is
         when Col_String  => return Bare & "$";
         when Col_Integer => return Bare & "%";
         when Col_Numeric => return Bare;
      end case;
   end Final_Column_Name;

   procedure Parse_Declared_Types
      (Spec     : String;
       Declared : out Declared_Vecs.Vector)
   is
      Start : Natural := Spec'First;

      procedure Add_One (Raw : String) is
         Trimmed : constant String := Trim (Raw, Ada.Strings.Both);
         Kind    : Declared_Type   := Dec_Float;
         Base    : Unbounded_String;
      begin
         if Trimmed'Length = 0 then
            raise SData_Core.Script_Error with
               "/TYPES= has an empty column entry";
         end if;
         if Trimmed (Trimmed'Last) = '$' then
            Kind := Dec_Character;
         elsif Trimmed (Trimmed'Last) = '%' then
            Kind := Dec_Integer;
         end if;
         Base := To_Unbounded_String
            (To_Upper (Strip_Type_Suffix (Trimmed)));
         if Length (Base) = 0 then
            raise SData_Core.Script_Error with
               "/TYPES= has an entry that is only a type suffix";
         end if;
         --  One rule, no exceptions: a column may be declared at most once.
         --  This rejects the contradictory "A$,A%" and the merely redundant
         --  "A$,A$" alike, rather than reasoning about which duplicates are
         --  harmless (ADR-084).
         for E of Declared loop
            if E.Name = Base then
               raise SData_Core.Script_Error with
                  "/TYPES= names column """ & To_String (Base) &
                  """ more than once";
            end if;
         end loop;
         Declared.Append ((Name => Base, Kind => Kind));
      end Add_One;

   begin
      Declared.Clear;
      if Spec'Length = 0 then
         return;
      end if;
      for I in Spec'Range loop
         if Spec (I) = ',' then
            Add_One (Spec (Start .. I - 1));
            Start := I + 1;
         end if;
      end loop;
      Add_One (Spec (Start .. Spec'Last));
   end Parse_Declared_Types;

   procedure Apply_Declared_Types
      (Declared     : Declared_Vecs.Vector;
       Col_Name_Vec : Name_Vecs.Vector;
       Col_Types    : in out Column_Type_Array;
       Col_Locked   : out Lock_Array;
       File_Name    : String)
   is
      N : constant Natural := Natural (Col_Name_Vec.Length);
   begin
      Col_Locked := (others => False);
      if Declared.Is_Empty then
         return;
      end if;

      for E of Declared loop
         declare
            Matched : Natural := 0;
         begin
            for I in 1 .. N loop
               if To_Upper (Strip_Type_Suffix
                              (To_String (Col_Name_Vec (I)))) =
                  To_String (E.Name)
               then
                  Matched := I;
                  exit;
               end if;
            end loop;

            --  Validate before changing anything a caller can observe, and
            --  hard-error rather than ignore: a typo'd declaration that were
            --  silently dropped would leave the column on inference, i.e.
            --  exactly the outcome /TYPES= exists to prevent (ADR-084; the
            --  same reasoning that made KEEP/DROP reject unknown names).
            if Matched = 0 then
               raise SData_Core.Script_Error with
                  """" & File_Name & """: /TYPES= names column """ &
                  To_String (E.Name) & """, which the file does not have";
            end if;

            declare
               New_Type : constant Column_Type :=
                  (case E.Kind is
                      when Dec_Float     => Col_Numeric,
                      when Dec_Integer   => Col_Integer,
                      when Dec_Character => Col_String);
               Raw      : constant String :=
                  To_String (Col_Name_Vec (Matched));
               Implied  : constant Column_Type :=
                  (if Raw'Length > 0 and then Raw (Raw'Last) = '$'
                   then Col_String
                   elsif Raw'Length > 0 and then Raw (Raw'Last) = '%'
                   then Col_Integer
                   else Col_Numeric);
               function Type_Word (T : Column_Type) return String is
                  (case T is
                      when Col_String  => "character",
                      when Col_Integer => "integer",
                      when Col_Numeric => "float");
            begin
               --  The header carries its own type only when it is suffixed;
               --  an unsuffixed header is "unspecified", not "declared
               --  float", so overriding it is not a conflict worth noting.
               if (Raw'Length > 0
                   and then (Raw (Raw'Last) = '$' or else Raw (Raw'Last) = '%'))
                  and then Implied /= New_Type
               then
                  SData_Core.IO.Put_Line_Error
                     ("Note: """ & File_Name & """: column """ &
                      Strip_Type_Suffix (Raw) & """ is declared " &
                      Type_Word (Implied) & " by the file header; /TYPES= " &
                      "overrides it to " & Type_Word (New_Type));
               end if;
               Col_Types (Matched)  := New_Type;
               Col_Locked (Matched) := True;
            end;
         end;
      end loop;
   end Apply_Declared_Types;

   overriding function Resolve_Entity
      (Handler   : Secure_Reader;
       Public_Id : Unicode.CES.Byte_Sequence;
       System_Id : Unicode.CES.Byte_Sequence)
       return Input_Sources.Input_Source_Access
   is
      pragma Unreferenced (Handler, Public_Id, System_Id);
      --  Resolve every external entity to an empty byte sequence: the parser
      --  uses this in place of opening the referenced file or URI, so no
      --  external resource is ever read.  The parser takes ownership of the
      --  returned access value and frees it.
      Empty : constant Input_Sources.Strings.String_Input_Access :=
         new Input_Sources.Strings.String_Input;
   begin
      Input_Sources.Strings.Open
         ("", Unicode.CES.Utf8.Utf8_Encoding, Empty.all);
      return Input_Sources.Input_Source_Access (Empty);
   end Resolve_Entity;

   function File_Base (File_Name : String) return String is
   begin
      for I in reverse File_Name'Range loop
         if File_Name (I) = '/' or else File_Name (I) = '\' then
            return File_Name (I + 1 .. File_Name'Last);
         end if;
      end loop;
      return File_Name;
   end File_Base;

   function File_Stem (Base : String) return String is
   begin
      for I in reverse Base'Range loop
         if Base (I) = '.' then
            return Base (Base'First .. I - 1);
         end if;
      end loop;
      return Base;
   end File_Stem;

   function Get_Text (N : DOM.Core.Node) return String is
      use DOM.Core;
      use DOM.Core.Nodes;
      Child : Node := First_Child (N);
      Res   : Unbounded_String := Null_Unbounded_String;
   begin
      while Child /= null loop
         if Node_Type (Child) = Text_Node then
            Append (Res, Node_Value (Child));
         elsif Node_Type (Child) = Element_Node then
            Append (Res, Get_Text (Child));
         end if;
         Child := Next_Sibling (Child);
      end loop;
      return To_String (Res);
   end Get_Text;

   function Detect_Inf (S : String) return Value is
      SU : constant String := To_Upper (S);
   begin
      if SU = "INF" or else SU = "+INF"
         or else SU = "INFINITY" or else SU = "+INFINITY"
      then
         return (Kind => Val_Numeric, Num_Val => Pos_Inf);
      elsif SU = "-INF" or else SU = "-INFINITY" then
         return (Kind => Val_Numeric, Num_Val => Neg_Inf);
      end if;
      return (Kind => Val_Missing);
   end Detect_Inf;

   procedure Apply_Name_Suffix_Types
      (Col_Name_Vec : Name_Vecs.Vector;
       Col_Types    : in out Column_Type_Array) is
   begin
      for I in 1 .. Natural (Col_Name_Vec.Length) loop
         declare
            Raw : constant String := To_String (Col_Name_Vec (I));
         begin
            if Raw'Length > 0 and then Raw (Raw'Last) = '$' then
               Col_Types (I) := Col_String;
            elsif Raw'Length > 0 and then Raw (Raw'Last) = '%' then
               Col_Types (I) := Col_Integer;
            end if;
         end;
      end loop;
   end Apply_Name_Suffix_Types;

   function Safe_Name (S : String; Default : String) return String is
      T : constant String := Trim (S, Ada.Strings.Both);

      --  Last index <= First + N - 1 that does not split a UTF-8 character.
      function Cut (N : Positive) return Positive is
         E : Positive := T'First + N - 1;
      begin
         while E > T'First
           and then Character'Pos (T (E + 1)) in 16#80# .. 16#BF#
         loop
            E := E - 1;
         end loop;
         return E;
      end Cut;
   begin
      if T = "" then return Default; end if;
      if T'Length > Max_Name_Len then
         --  F29: a longer name is cut to the limit; say so, because two long
         --  names that differ only after the cut then collide and one column
         --  is lost.
         SData_Core.IO.Put_Line_Error
            ("Warning: column name """ & T (T'First .. Cut (20))
             & "..."" is" & Natural'Image (T'Length)
             & " characters long; truncated to" & Natural'Image (Max_Name_Len));
         return T (T'First .. Cut (Max_Name_Len));
      end if;
      return T;
   end Safe_Name;

   procedure Check_Sheet_Limits
     (Fmt : String; Cols : Natural; Data_Rows : Natural)
   is
      Max_Cols : constant := 16_384;
      Max_Rows : constant := 1_048_576;
   begin
      if Cols > Max_Cols then
         raise SData_Core.Script_Error with
            "SAVE: " & Fmt & " sheets are limited to 16384 columns (this table has "
            & Ada.Strings.Fixed.Trim (Natural'Image (Cols), Ada.Strings.Both)
            & "); use CSV";
      elsif Data_Rows + 1 > Max_Rows then
         raise SData_Core.Script_Error with
            "SAVE: " & Fmt & " sheets are limited to 1048576 rows including the header"
            & " (this table has "
            & Ada.Strings.Fixed.Trim (Natural'Image (Data_Rows), Ada.Strings.Both)
            & " data rows); use CSV";
      end if;
   end Check_Sheet_Limits;

   function Col_To_Letters (Col : Positive) return String is
      C   : Natural := Col;
      Res : String (1 .. 10);
      Idx : Natural := 10;
   begin
      while C > 0 loop
         declare
            Remm : constant Natural := (C - 1) mod 26;
         begin
            Res (Idx) := Character'Val (Character'Pos ('A') + Remm);
            C   := (C - 1) / 26;
            Idx := Idx - 1;
         end;
      end loop;
      return Res (Idx + 1 .. 10);
   end Col_To_Letters;

   Dropped_Controls : Natural := 0;

   procedure Reset_Dropped_Controls is
   begin
      Dropped_Controls := 0;
   end Reset_Dropped_Controls;

   procedure Report_Dropped_Controls (Fmt : String) is
   begin
      if Dropped_Controls > 0 then
         SData_Core.IO.Put_Line_Error
            ("Warning: SAVE: removed"
             & Natural'Image (Dropped_Controls)
             & " control character(s) that " & Fmt & " cannot hold");
         Dropped_Controls := 0;
      end if;
   end Report_Dropped_Controls;

   function Escape_XML (S : String) return String is
      Res : Unbounded_String := Null_Unbounded_String;
   begin
      for I in S'Range loop
         case S (I) is
            when Character'Val (1) .. Character'Val (8)
               | Character'Val (11) | Character'Val (12)
               | Character'Val (14) .. Character'Val (31) =>
               Dropped_Controls := Dropped_Controls + 1;
            when '&'  => Append (Res, "&amp;");
            when '<'  => Append (Res, "&lt;");
            when '>'  => Append (Res, "&gt;");
            when '"'  => Append (Res, "&quot;");
            when '''  => Append (Res, "&apos;");
            when others => Append (Res, S (I));
         end case;
      end loop;
      return To_String (Res);
   end Escape_XML;

   function Has_Formulas_XML (Temp_File : String; Is_ODF : Boolean) return Boolean is
      File   : Ada.Text_IO.File_Type;
      Line   : String (1 .. 8192);
      Last   : Natural;
      Marker : constant String := (if Is_ODF then "table:formula=" else "<f");
   begin
      Ada.Text_IO.Open (File, Ada.Text_IO.In_File, Temp_File);
      while not Ada.Text_IO.End_Of_File (File) loop
         Ada.Text_IO.Get_Line (File, Line, Last);
         if Index (Line (1 .. Last), Marker) > 0 then
            Ada.Text_IO.Close (File);
            return True;
         end if;
      end loop;
      Ada.Text_IO.Close (File);
      return False;
   exception
      when others =>
         if Ada.Text_IO.Is_Open (File) then Ada.Text_IO.Close (File); end if;
         return False;
   end Has_Formulas_XML;

   --  Locates a `timeout`(1) utility to bound Convert_Via_LibreOffice's
   --  soffice call, mirroring the PATH-preference logic in sdata's
   --  SYSTEM/SHELL timeout (ADR-037): prefer GNU
   --  coreutils' `gtimeout` (the name it installs under on macOS/BSD, where
   --  the bare `timeout` may be a different, noisier utility), falling
   --  back to `timeout`. Returns null if neither is on PATH, so the caller
   --  can fall back to an unbounded call rather than fail outright --
   --  unlike SHELL's OPTIONS SHELLTIMEOUT (an explicit user request that
   --  must fail loudly if it can't be honored), this is opportunistic
   --  defense-in-depth with no user-visible toggle, so degrading gracefully
   --  is the right default. Not shared with sdata_core-system.adb's own
   --  private Resolve_Timeout_Cmd (not part of that package's public
   --  contract) -- the two call sites have different failure semantics
   --  (loud-fail-if-requested vs. quiet-degrade), so duplicating this
   --  ~10-line lookup is clearer than forcing a shared abstraction across
   --  them.
   function Locate_Timeout_Exec return GNAT.OS_Lib.String_Access is
      G : constant GNAT.OS_Lib.String_Access :=
         GNAT.OS_Lib.Locate_Exec_On_Path ("gtimeout");
   begin
      if G /= null then
         return G;
      end if;
      return GNAT.OS_Lib.Locate_Exec_On_Path ("timeout");
   end Locate_Timeout_Exec;

   function Convert_Via_LibreOffice
     (File_Name : String; Fmt : Format_Type) return String
   is
      Soffice_Acc : GNAT.OS_Lib.String_Access :=
         GNAT.OS_Lib.Locate_Exec_On_Path ("soffice");
      Target_Ext : constant String := (if Fmt = ODF then "xlsx" else "ods");
      Dir        : constant String := "/tmp/";
      Base_Stem  : constant String := File_Stem (File_Base (File_Name));
      Converted  : constant String := Dir & Base_Stem & "." & Target_Ext;

      --  Fixed, non-configurable wall-clock bound (not an OPTIONS key --
      --  this guards an internal implementation detail of the ODF/OOXML
      --  conversion path, not a behavior a script has any reason to tune).
      --  Generous enough that ordinary conversions never approach it; only
      --  exists to
      --  turn a hang into a bounded failure.
      Timeout_Secs : constant String := "90";

      Status : Integer;
   begin
      if Soffice_Acc = null then
         return "";
      end if;

      --  Resolved only once soffice is confirmed present -- resolving this
      --  unconditionally in the declarative part, alongside Soffice_Acc,
      --  would leak the resolved String_Access on the early return above
      --  whenever a timeout utility was on PATH but soffice was not.
      declare
         Timeout_Acc : GNAT.OS_Lib.String_Access := Locate_Timeout_Exec;
      begin
         --  The bug this fixes: File_Name was never appended to Args, so
         --  soffice was invoked with no input file and (depending on
         --  version/platform) waited indefinitely -- an unbounded hang on
         --  ordinary, spec-compliant input, not a fast failure.
         if Timeout_Acc /= null then
            --  Argv-based invocation throughout: `timeout`/`gtimeout` execs
            --  soffice directly (no shell), so File_Name -- which may
            --  contain spaces or shell metacharacters -- never needs
            --  quoting and cannot reach a shell interpreter.
            declare
               A1 : GNAT.OS_Lib.String_Access := new String'(Timeout_Secs);
               A2 : GNAT.OS_Lib.String_Access := new String'("soffice");
               A3 : GNAT.OS_Lib.String_Access := new String'("--headless");
               A4 : GNAT.OS_Lib.String_Access := new String'("--convert-to");
               A5 : GNAT.OS_Lib.String_Access := new String'(Target_Ext);
               A6 : GNAT.OS_Lib.String_Access := new String'("--outdir");
               A7 : GNAT.OS_Lib.String_Access := new String'(Dir);
               A8 : GNAT.OS_Lib.String_Access := new String'(File_Name);
               Args : constant GNAT.OS_Lib.Argument_List :=
                  (1 => A1, 2 => A2, 3 => A3, 4 => A4,
                   5 => A5, 6 => A6, 7 => A7, 8 => A8);
            begin
               Status := GNAT.OS_Lib.Spawn (Timeout_Acc.all, Args);
               GNAT.OS_Lib.Free (A1); GNAT.OS_Lib.Free (A2);
               GNAT.OS_Lib.Free (A3); GNAT.OS_Lib.Free (A4);
               GNAT.OS_Lib.Free (A5); GNAT.OS_Lib.Free (A6);
               GNAT.OS_Lib.Free (A7); GNAT.OS_Lib.Free (A8);
            end;
         else
            --  No timeout utility on PATH: fall back to the unbounded call
            --  (still correctly includes File_Name -- the required part of
            --  this fix does not depend on timeout being available).
            declare
               A1 : GNAT.OS_Lib.String_Access := new String'("--headless");
               A2 : GNAT.OS_Lib.String_Access := new String'("--convert-to");
               A3 : GNAT.OS_Lib.String_Access := new String'(Target_Ext);
               A4 : GNAT.OS_Lib.String_Access := new String'("--outdir");
               A5 : GNAT.OS_Lib.String_Access := new String'(Dir);
               A6 : GNAT.OS_Lib.String_Access := new String'(File_Name);
               Args : constant GNAT.OS_Lib.Argument_List :=
                  (1 => A1, 2 => A2, 3 => A3, 4 => A4, 5 => A5, 6 => A6);
            begin
               Status := GNAT.OS_Lib.Spawn (Soffice_Acc.all, Args);
               GNAT.OS_Lib.Free (A1); GNAT.OS_Lib.Free (A2);
               GNAT.OS_Lib.Free (A3); GNAT.OS_Lib.Free (A4);
               GNAT.OS_Lib.Free (A5); GNAT.OS_Lib.Free (A6);
            end;
         end if;

         --  No null guard needed -- GNAT.OS_Lib.Free (an
         --  Ada.Unchecked_Deallocation instance) is a documented no-op on a
         --  null access value, same as the unconditional Free (Soffice_Acc)
         --  below.
         GNAT.OS_Lib.Free (Timeout_Acc);
      end;

      GNAT.OS_Lib.Free (Soffice_Acc);

      --  A fired timeout is treated the same as any other conversion
      --  failure: Is_Regular_File (Converted) will be False, so this falls
      --  through to the existing "" return, which both call sites already
      --  handle as "conversion unavailable" and fall back to the file's
      --  cached (pre-formula) values -- graceful degradation, not a new
      --  exception path.
      if Status = 0 and then GNAT.OS_Lib.Is_Regular_File (Converted) then
         return Converted;
      end if;
      return "";
   end Convert_Via_LibreOffice;

   -----------------------------
   -- Warn_If_Duplicate_Name --
   -----------------------------
   procedure Warn_If_Duplicate_Name
      (File_Name  : String;
       Final_Name : String;
       Seen       : in out Name_Sets.Set)
   is
      Upper_Name : constant String := To_Upper (Final_Name);
   begin
      if Seen.Contains (Upper_Name) then
         SData_Core.IO.Put_Line_Error
            ("Warning: """ & File_Name & """, duplicate column name """ &
             Final_Name & """ -- last occurrence wins");
      else
         --  ADR-0028: Insert only when genuinely new -- Set.Insert on an
         --  already-present element raises Constraint_Error, unlike the
         --  old Vector.Append, which silently duplicated harmlessly.
         Seen.Insert (Upper_Name);
      end if;
   end Warn_If_Duplicate_Name;

end SData_Core.File_IO.Helpers;