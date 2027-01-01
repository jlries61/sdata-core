--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with SData_Core.Real_Functions; use SData_Core.Real_Functions;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with SData_Core.Values; use SData_Core.Values;

package body SData_Core.Evaluator.Aggregate_Fns is

   type Stats_Pass_Result is record
      N_Count     : Natural    := 0;
      NMISS_Count : Natural    := 0;
      Sum         : Long_Float := 0.0;
      --  F14 (2026-10-19 stress test): variance is accumulated with
      --  Welford's update (running mean + sum of squared deviations M2)
      --  rather than as the textbook sum-of-squares difference, which
      --  cancels catastrophically (negative variances, a Sqrt domain error
      --  on constant columns, and overflow of the squares for values around
      --  1e155).  M2 >= 0 by construction.
      Mean_W      : Long_Float := 0.0;
      M2          : Long_Float := 0.0;
      Min_V       : Long_Float := 0.0;
      Max_V       : Long_Float := 0.0;
      Has_Values  : Boolean    := False;
   end record;

   function Compute_Stats_Pass (Vals : Value_Vectors.Vector) return Stats_Pass_Result is
      R : Stats_Pass_Result;
   begin
      for V of Vals loop
         if V.Kind = Val_Missing then
            R.NMISS_Count := R.NMISS_Count + 1;
         else
            declare FV : constant Long_Float := Long_Float (Convert_To_Real (V));
            begin
               R.N_Count := R.N_Count + 1;
               R.Sum     := R.Sum + FV;
               declare
                  Dev : constant Long_Float := FV - R.Mean_W;
               begin
                  R.Mean_W := R.Mean_W + Dev / Long_Float (R.N_Count);
                  R.M2     := R.M2 + Dev * (FV - R.Mean_W);
               end;
               if not R.Has_Values then
                  R.Min_V := FV; R.Max_V := FV; R.Has_Values := True;
               else
                  if FV < R.Min_V then R.Min_V := FV; end if;
                  if FV > R.Max_V then R.Max_V := FV; end if;
               end if;
            end;
         end if;
      end loop;
      return R;
   end Compute_Stats_Pass;

   function Handle_Sum (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
   begin
      if R.N_Count = 0 then return (Kind => Val_Missing); end if;
      return Numeric_Result_Checked (Real (R.Sum));
   end Handle_Sum;

   function Handle_Mean (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
   begin
      if R.N_Count = 0 then return (Kind => Val_Missing); end if;
      return Numeric_Result_Checked (Real (R.Sum / Long_Float (R.N_Count)));
   end Handle_Mean;

   function Handle_Var_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R  : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
      NF : Long_Float;
   begin
      if R.N_Count < 2 then return (Kind => Val_Missing); end if;
      NF := Long_Float (R.N_Count);
      return Numeric_Result_Checked (Real (R.M2 / (NF - 1.0)));
   end Handle_Var_Fn;

   function Handle_Std_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R  : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
      NF : Long_Float;
   begin
      if R.N_Count < 2 then return (Kind => Val_Missing); end if;
      NF := Long_Float (R.N_Count);
      return Numeric_Result_Checked (Sqrt (Real (R.M2 / (NF - 1.0))));
   end Handle_Std_Fn;

   function Handle_Min_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
   begin
      if R.N_Count = 0 then return (Kind => Val_Missing); end if;
      --  Numeric_Result_Checked (not a raw Value literal) because
      --  Compute_Stats_Pass's running Min_V is seeded from the first
      --  non-missing value and updated only via a plain "<" comparison:
      --  under IEEE 754, every comparison against NaN is False, so a NaN
      --  as the *first* value in the group freezes Min_V at NaN for the
      --  rest of the group with no later value ever able to replace it.
      --  Without this guard that silently returns a wrong MIN() instead of
      --  the domain error every other numeric aggregate (SUM/MEAN/VAR/STD)
      --  already raises for the same underlying condition (issue #71).
      return Numeric_Result_Checked (Real (R.Min_V));
   end Handle_Min_Fn;

   function Handle_Max_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      R : constant Stats_Pass_Result := Compute_Stats_Pass (Vals);
   begin
      if R.N_Count = 0 then return (Kind => Val_Missing); end if;
      --  See Handle_Min_Fn: same NaN-freeze failure mode, symmetric fix.
      return Numeric_Result_Checked (Real (R.Max_V));
   end Handle_Max_Fn;

   function Handle_N_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      Count : Integer := 0;
   begin
      for V of Vals loop
         if not (V.Kind = Val_Missing
                 or else (V.Kind = Val_String and then Length (V.Str_Val) = 0))
         then
            Count := Count + 1;
         end if;
      end loop;
      return (Kind => Val_Integer, Int_Val => Int (Count));
   end Handle_N_Fn;

   --  NDISTINCT: the number of distinct non-missing values (same notion of
   --  present as N: missing and the empty string are skipped).  Numbers
   --  compare exactly, an Integer and a Numeric by value (1 = 1.0); numbers
   --  sort before strings and strings compare case-sensitively.  Sort-and-
   --  count: O(n log n), one copy of the present values.
   function Distinct_Less (A, B : Value) return Boolean is
   begin
      if A.Kind = Val_String or else B.Kind = Val_String then
         if A.Kind = Val_String and then B.Kind = Val_String then
            return A.Str_Val < B.Str_Val;
         end if;
         return A.Kind /= Val_String;   --  numbers before strings
      elsif A.Kind = Val_Integer and then B.Kind = Val_Integer then
         return A.Int_Val < B.Int_Val;
      else
         return Convert_To_Real (A) < Convert_To_Real (B);
      end if;
   end Distinct_Less;

   package Distinct_Sorting is new Value_Vectors.Generic_Sorting (Distinct_Less);

   function Handle_Ndistinct_Fn
     (Name : String; Vals : Value_Vectors.Vector) return Value
   is
      pragma Unreferenced (Name);
      Present : Value_Vectors.Vector;
      Count   : Integer := 0;
   begin
      for V of Vals loop
         if not (V.Kind = Val_Missing
                 or else (V.Kind = Val_String and then Length (V.Str_Val) = 0))
         then
            Present.Append (V);
         end if;
      end loop;
      Distinct_Sorting.Sort (Present);
      for I in 1 .. Natural (Present.Length) loop
         if I = 1
           or else Distinct_Less (Present.Element (I - 1), Present.Element (I))
         then
            Count := Count + 1;
         end if;
      end loop;
      return (Kind => Val_Integer, Int_Val => Int (Count));
   end Handle_Ndistinct_Fn;

   function Handle_Nmiss_Fn (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      Count : Integer := 0;
   begin
      for V of Vals loop
         if V.Kind = Val_Missing or else (V.Kind = Val_String and then Length (V.Str_Val) = 0) then
            Count := Count + 1;
         end if;
      end loop;
      return (Kind => Val_Integer, Int_Val => Int (Count));
   end Handle_Nmiss_Fn;

   function Handle_Gmean (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      Log_Sum : Long_Float := 0.0;
      N_Count : Natural   := 0;
   begin
      for V of Vals loop
         if V.Kind /= Val_Missing then
            declare FV : constant Real := Convert_To_Real (V);
            begin
               if FV <= 0.0 then return (Kind => Val_Missing); end if;
               Log_Sum := Log_Sum + Long_Float (Log (FV));
               N_Count := N_Count + 1;
            end;
         end if;
      end loop;
      if N_Count = 0 then return (Kind => Val_Missing); end if;
      return Num_Result (Exp (Real (Log_Sum / Long_Float (N_Count))));
   end Handle_Gmean;

   function Handle_Hmean (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      Recip_Sum : Long_Float := 0.0;
      N_Count   : Natural   := 0;
   begin
      for V of Vals loop
         if V.Kind /= Val_Missing then
            declare FV : constant Long_Float := Long_Float (Convert_To_Real (V));
            begin
               if FV = 0.0 then return (Kind => Val_Missing); end if;
               Recip_Sum := Recip_Sum + 1.0 / FV;
               N_Count   := N_Count + 1;
            end;
         end if;
      end loop;
      if N_Count = 0 then return (Kind => Val_Missing); end if;
      return Num_Result (Real (Long_Float (N_Count) / Recip_Sum));
   end Handle_Hmean;

   function Handle_Median (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      package Float_Vecs is new Ada.Containers.Vectors (Positive, Real);
      package Float_Sort  is new Float_Vecs.Generic_Sorting;
      FVals   : Float_Vecs.Vector;
      N_Count : Natural := 0;
   begin
      for I in 1 .. Integer (Vals.Length) loop
         declare V : constant Value := Vals.Element (I);
         begin
            if V.Kind /= Val_Missing then
               FVals.Append (Convert_To_Real (V));
               N_Count := N_Count + 1;
            end if;
         end;
      end loop;
      if N_Count = 0 then return (Kind => Val_Missing); end if;
      Float_Sort.Sort (FVals);
      if N_Count mod 2 = 1 then
         return Num_Result (FVals.Element ((N_Count + 1) / 2));
      else
         return Num_Result ((FVals.Element (N_Count / 2) + FVals.Element (N_Count / 2 + 1)) / 2.0);
      end if;
   end Handle_Median;

   --  Compute_Percentile — shared core for Handle_Pctl (ADR-075/sdata#93).
   --  Linear interpolation between order statistics (the "R-7" / NIST
   --  method 7 / Excel PERCENTILE.INC definition): rank = P/100*(N-1)+1,
   --  interpolating between the order statistics at floor(rank) and
   --  ceil(rank). This is a direct generalization of Handle_Median's own
   --  formula above -- verified algebraically to reduce to it exactly at
   --  P = 50 for both odd and even N (see ADR-075) -- so MEDIAN and PCTL(x,
   --  50) always agree, though MEDIAN keeps its own handler rather than
   --  delegating, per the issue's own scope (not asked to alias them).
   function Compute_Percentile
     (P : Natural; Vals : Value_Vectors.Vector) return Value
   is
      package Float_Vecs is new Ada.Containers.Vectors (Positive, Real);
      package Float_Sort  is new Float_Vecs.Generic_Sorting;
      FVals   : Float_Vecs.Vector;
      N_Count : Natural := 0;
   begin
      for I in 1 .. Integer (Vals.Length) loop
         declare V : constant Value := Vals.Element (I);
         begin
            if V.Kind /= Val_Missing then
               FVals.Append (Convert_To_Real (V));
               N_Count := N_Count + 1;
            end if;
         end;
      end loop;
      if N_Count = 0 then return (Kind => Val_Missing); end if;
      Float_Sort.Sort (FVals);
      declare
         Rank : constant Real := Real (P) / 100.0 * Real (N_Count - 1) + 1.0;
         Lo   : constant Positive := Positive (Real'Floor (Rank));
         Hi   : constant Positive := Positive (Real'Ceiling (Rank));
         Frac : constant Real := Rank - Real (Lo);
      begin
         return Num_Result
           (FVals.Element (Lo)
            + Frac * (FVals.Element (Hi) - FVals.Element (Lo)));
      end;
   end Compute_Percentile;

   --  Handle_Pctl — the PCTL aggregate (ADR-075/sdata#93). Vals arrives with
   --  the percentile as its LAST element (a trailing sentinel appended by
   --  the caller -- Execute_AGGREGATE's Emit_Group, Execute_STATS's per-
   --  (group x variable) dispatch loop, or Evaluate_Function's own generic
   --  argument-flattening when PCTL is used in an ordinary expression) and
   --  every preceding element as data. This keeps Fn_Handler's shared
   --  (Name, Vals) signature completely unchanged -- see ADR-075's
   --  "Alternative rejected" for why widening it was not an option.
   function Handle_Pctl (Name : String; Vals : Value_Vectors.Vector) return Value is
      pragma Unreferenced (Name);
      N : constant Natural := Natural (Vals.Length);
   begin
      if N = 0 then
         raise SData_Core.Script_Error with
           "PCTL: internal error -- no percentile argument present";
      end if;
      declare
         P_Val : constant Value := Vals.Element (N);
      begin
         if P_Val.Kind /= Val_Integer then
            raise SData_Core.Script_Error with
              "PCTL: percentile argument must be an integer";
         end if;
         if P_Val.Int_Val < 0 or else P_Val.Int_Val > 100 then
            raise SData_Core.Script_Error with
              "PCTL: percentile must be between 0 and 100, got"
              & P_Val.Int_Val'Image;
         end if;
         declare
            Data : Value_Vectors.Vector;
         begin
            for I in 1 .. N - 1 loop
               Data.Append (Vals.Element (I));
            end loop;
            return Compute_Percentile (Natural (P_Val.Int_Val), Data);
         end;
      end;
   end Handle_Pctl;

   ---------------------------------------------------------------------------

   procedure Register is
      --  Numeric-only aggregates: accept numeric input, reject character.
      Num  : constant Aggregate_Metadata := (Accepts_Numeric   => True,
                                             Accepts_Character => False);
      --  N and NMISS additionally accept character input (they count rows /
      --  count missings regardless of value type).
      Both : constant Aggregate_Metadata := (Accepts_Numeric   => True,
                                             Accepts_Character => True);
   begin
      Dispatch_Table.Insert ("SUM",    Handle_Sum'Access);
      Dispatch_Table.Insert ("MEAN",   Handle_Mean'Access);
      Dispatch_Table.Insert ("STD",    Handle_Std_Fn'Access);
      Dispatch_Table.Insert ("VAR",    Handle_Var_Fn'Access);
      Dispatch_Table.Insert ("MIN",    Handle_Min_Fn'Access);
      Dispatch_Table.Insert ("MAX",    Handle_Max_Fn'Access);
      Dispatch_Table.Insert ("N",      Handle_N_Fn'Access);
      Dispatch_Table.Insert ("NMISS",  Handle_Nmiss_Fn'Access);
      Dispatch_Table.Insert ("NDISTINCT", Handle_Ndistinct_Fn'Access);
      Dispatch_Table.Insert ("GMEAN",  Handle_Gmean'Access);
      Dispatch_Table.Insert ("HMEAN",  Handle_Hmean'Access);
      Dispatch_Table.Insert ("MEDIAN", Handle_Median'Access);
      Dispatch_Table.Insert ("PCTL",   Handle_Pctl'Access);

      --  Paired aggregate-only type metadata (per ADR-046 / architect C1).
      Aggregate_Meta_Table.Insert ("SUM",    Num);
      Aggregate_Meta_Table.Insert ("MEAN",   Num);
      Aggregate_Meta_Table.Insert ("STD",    Num);
      Aggregate_Meta_Table.Insert ("VAR",    Num);
      Aggregate_Meta_Table.Insert ("MIN",    Num);
      Aggregate_Meta_Table.Insert ("MAX",    Num);
      Aggregate_Meta_Table.Insert ("N",      Both);
      Aggregate_Meta_Table.Insert ("NMISS",  Both);
      Aggregate_Meta_Table.Insert ("NDISTINCT", Both);
      Aggregate_Meta_Table.Insert ("GMEAN",  Num);
      Aggregate_Meta_Table.Insert ("HMEAN",  Num);
      Aggregate_Meta_Table.Insert ("MEDIAN", Num);
      Aggregate_Meta_Table.Insert ("PCTL",   Num);

      --  Arity metadata.  Aggregates are variadic (row-wise across the whole
      --  argument list / a whole group column), so Max is Natural'Last.  Most
      --  need at least one value; N and NMISS additionally accept the zero-arg
      --  form (N() is the group row count), hence Min = 0 for those.
      Register_Arity ("SUM",    1, Natural'Last);
      Register_Arity ("MEAN",   1, Natural'Last);
      Register_Arity ("STD",    1, Natural'Last);
      Register_Arity ("VAR",    1, Natural'Last);
      Register_Arity ("MIN",    1, Natural'Last);
      Register_Arity ("MAX",    1, Natural'Last);
      Register_Arity ("N",      0, Natural'Last);
      Register_Arity ("NMISS",  0, Natural'Last);
      Register_Arity ("NDISTINCT", 1, Natural'Last);
      Register_Arity ("GMEAN",  1, Natural'Last);
      Register_Arity ("HMEAN",  1, Natural'Last);
      Register_Arity ("MEDIAN", 1, Natural'Last);
      --  PCTL(var, p): exactly 2 syntactic arguments (the ordinary-
      --  expression / Evaluate_Function path only -- Execute_AGGREGATE and
      --  Execute_STATS invoke Call_Function directly and never consult
      --  Function_Arity at all; confirmed its sole call site ecosystem-wide
      --  is sdata-interpreter.adb's Check_Expr).
      Register_Arity ("PCTL",   2, 2);
   end Register;

begin
   Register;
end SData_Core.Evaluator.Aggregate_Fns;