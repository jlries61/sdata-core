--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

with GNAT.Ctrl_C;
with GNAT.OS_Lib;
with Interfaces.C;

package body SData_Core.Signals is

   procedure Register_Cleanup_Path (Path : String) is
   begin
      Signal_Trap.Set_Path (Path);
   end Register_Cleanup_Path;

   procedure Clear_Cleanup_Path is
   begin
      Signal_Trap.Clear_Path;
   end Clear_Cleanup_Path;

   --  F44 state.  Plain atomic variables, not a protected object: they are
   --  written from the Ctrl-C handler, which runs in signal context.  The
   --  handler must also not allocate or use Text_IO, so it writes with the raw
   --  write(2) wrapper from constant strings and the prompt buffer.
   Interactive : Boolean := False;
   pragma Atomic (Interactive);
   Idle        : Boolean := False;
   pragma Atomic (Idle);
   Pending     : Boolean := False;
   pragma Atomic (Pending);
   Prompt_Buf  : String (1 .. 16) := (others => ' ');
   Prompt_Len  : Natural := 0;
   pragma Atomic (Prompt_Len);

   Idle_Hint : constant String :=
      ASCII.LF & "Use QUIT or Ctrl-D to exit." & ASCII.LF;

   function C_Isatty (Fd : Interfaces.C.int) return Interfaces.C.int;
   pragma Import (C, C_Isatty, "isatty");

   function Stdin_Is_Terminal return Boolean is
      use type Interfaces.C.int;
   begin
      return C_Isatty (0) /= 0;
   end Stdin_Is_Terminal;

   procedure Set_Interactive (On : Boolean) is
   begin
      Interactive := On;
      if not On then
         Idle := False;
         Pending := False;
      end if;
   end Set_Interactive;

   procedure Set_Idle (Idle : Boolean; Prompt : String := "") is
      N : constant Natural := Natural'Min (Prompt'Length, Prompt_Buf'Length);
   begin
      if Idle then
         --  Publish the prompt before the flag that makes the handler use it.
         Prompt_Buf (1 .. N) := Prompt (Prompt'First .. Prompt'First + N - 1);
         Prompt_Len := N;
      end if;
      SData_Core.Signals.Idle := Idle;
   end Set_Idle;

   function Interrupt_Pending return Boolean is (Pending);

   procedure Clear_Interrupt is
   begin
      Pending := False;
   end Clear_Interrupt;

   procedure Check_Interrupt is
   begin
      if Pending then
         Pending := False;
         raise SData_Core.Interrupted with "Interrupted";
      end if;
   end Check_Interrupt;

   --  Called by GNAT.Ctrl_C_Handlers on SIGINT (Ctrl-C).
   procedure On_Ctrl_C is
      Path : constant String := Signal_Trap.Current_Path;
      S    : Boolean;
      pragma Warnings (Off, S);
      Ignored : Integer;
      pragma Unreferenced (Ignored);
   begin
      if Interactive then
         if Idle then
            --  Waiting at the prompt: say how to leave, redraw the prompt.
            Ignored := GNAT.OS_Lib.Write
               (GNAT.OS_Lib.Standout, Idle_Hint'Address, Idle_Hint'Length);
            if Prompt_Len > 0 then
               Ignored := GNAT.OS_Lib.Write
                  (GNAT.OS_Lib.Standout, Prompt_Buf'Address, Prompt_Len);
            end if;
            return;
         elsif not Pending then
            --  A step is running: ask it to stop at its next poll point.
            Pending := True;
            return;
         end if;
         --  Pending already: the first request was never acted on (the code
         --  in progress does not poll).  Fall through and exit, as always.
      end if;
      if Path'Length > 0 then
         GNAT.OS_Lib.Delete_File (Path, S);
      end if;
      GNAT.OS_Lib.OS_Exit (128 + 2);
   end On_Ctrl_C;

   protected body Signal_Trap is

      procedure Set_Path (Path : String) is
      begin
         Temp_Path (1 .. Path'Length) := Path;
         Temp_Path_Len := Path'Length;
      end Set_Path;

      procedure Clear_Path is
      begin
         Temp_Path_Len := 0;
      end Clear_Path;

      function Current_Path return String is
      begin
         return Temp_Path (1 .. Temp_Path_Len);
      end Current_Path;

      procedure On_SIGTERM is
         S : Boolean;
         pragma Warnings (Off, S);
      begin
         if Temp_Path_Len > 0 then
            GNAT.OS_Lib.Delete_File (Temp_Path (1 .. Temp_Path_Len), S);
         end if;
         GNAT.OS_Lib.OS_Exit (128 + 15);
      end On_SIGTERM;

   end Signal_Trap;

begin
   --  Register the Ctrl-C (SIGINT) handler at package elaboration time.
   --  SIGTERM is registered via pragma Attach_Handler in the protected object.
   GNAT.Ctrl_C.Install_Handler (On_Ctrl_C'Access);
end SData_Core.Signals;