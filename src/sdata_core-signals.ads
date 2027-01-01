--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

--  Package SData_Core.Signals registers POSIX signal handlers that delete the
--  SQLite backing-store temp file before the process exits on SIGTERM or
--  SIGINT (Ctrl-C).
--
--  SIGTERM is handled via Ada.Interrupts pragma Attach_Handler.
--  SIGINT is reserved by the GNAT runtime; it is handled via
--  GNAT.Ctrl_C_Handlers, which cooperates with the Ada runtime.
--
--  SIGKILL cannot be caught by any mechanism — that is a kernel constraint.
--  SIGTERM (kill/OOM killer) and SIGINT (Ctrl-C) cover the majority of
--  abnormal-termination cases that would leave orphaned temp files.

with Ada.Interrupts.Names;

package SData_Core.Signals is

   --  Record the backing-store temp file path so the signal handlers can
   --  delete it.  Called by SData.Table when the SQLite store is activated.
   procedure Register_Cleanup_Path (Path : String);

   --  Clear the registered path.  Called by SData.Table when the backing
   --  store is deactivated (Finalize has already deleted the file).
   procedure Clear_Cleanup_Path;

   --  F44: interactive Ctrl-C.  Off by default (batch mode, data-vandal): a
   --  Ctrl-C then cleans up the temp file and exits with status 130, as it
   --  always has.  The REPL turns this on, and Ctrl-C then means:
   --    * while the REPL waits for a line (Set_Idle (True, ...)): print a hint
   --      and the prompt again, and carry on;
   --    * while a step runs: set a flag that the running code polls with
   --      Check_Interrupt, which raises SData_Core.Interrupted;
   --    * a SECOND Ctrl-C before the first has been acted on exits as before,
   --      so an operation that never polls can still be stopped.
   procedure Set_Interactive (On : Boolean);

   --  True when standard input is a terminal (isatty(0)).  The REPL turns
   --  interactive Ctrl-C on only then: a piped script (`sdata < s.cmd`) that
   --  is interrupted should stop, not cancel one RUN and carry on with the
   --  rest of the script.
   function Stdin_Is_Terminal return Boolean;

   --  The REPL is (True) or is no longer (False) blocked reading a line.
   --  Prompt is what to show again after the hint (e.g. "sdata> ").
   procedure Set_Idle (Idle : Boolean; Prompt : String := "");

   --  True when a Ctrl-C has arrived that has not yet been acted on.
   function Interrupt_Pending return Boolean;

   --  Forget a pending interrupt (the REPL does this at the top of each loop,
   --  so a Ctrl-C that arrived just after a step finished cannot cancel the
   --  next one).
   procedure Clear_Interrupt;

   --  Poll point for long-running code: if a Ctrl-C is pending, clear it and
   --  raise SData_Core.Interrupted.  Cheap (one atomic read).
   procedure Check_Interrupt;

private

   protected Signal_Trap is
      procedure Set_Path (Path : String);
      procedure Clear_Path;
      function  Current_Path return String;
      procedure On_SIGTERM;
      pragma Attach_Handler (On_SIGTERM, Ada.Interrupts.Names.SIGTERM);
   private
      Temp_Path     : String (1 .. Max_Path_Len) := (others => ' ');
      Temp_Path_Len : Natural            := 0;
   end Signal_Trap;

end SData_Core.Signals;