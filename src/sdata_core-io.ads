--  Copyright (C) 2026-2027 John L. Ries <john@theyarnbard.com>
--  License: GNU General Public License v3 or later, with GCC Runtime Library Exception 3.1
--  See LICENSE or <https://www.gnu.org/licenses/gpl-3.0.html>

package SData_Core.IO is

   procedure Put (Item : String);
   procedure Put_Line (Item : String);
   procedure New_Line;

   procedure Put_Error (Item : String);
   procedure Put_Line_Error (Item : String);

   --  Emit a throttled record-count progress line to stderr when
   --  SData_Core.Config.Progress is set (no-op otherwise).  Callers pass the
   --  running Count each iteration; a line is written every 10,000 records and
   --  whenever Final is True.  Phase labels the operation ("USE", "RUN",
   --  "SORT").  Uses a carriage return so the counter updates in place on a
   --  terminal; Final terminates the line with a newline.
   procedure Show_Progress
     (Phase : String; Count : Natural; Final : Boolean := False);

   --  Redirect console output to Filename.  TXTFMT ("", AUTO, LF, CRLF, CR)
   --  and Charset ("", AUTO, UTF-8, ASCII, UTF-16, UTF-16LE, UTF-16BE) fix the
   --  line ending and encoding for this file; "" means LF and UTF-8.  Under
   --  ASCII a non-ASCII byte in ordinary output raises Script_Error.
   procedure Open_Output (Filename : String;
                          TXTFMT   : String := "";
                          Charset  : String := "");
   procedure Close_Output;
   function Is_Redirected return Boolean;

   procedure Set_Interactive (Val : Boolean);
   function Is_Interactive return Boolean;
   procedure Set_Local_Echo (Val : Boolean);
   function Is_Local_Echo return Boolean;

   --  External pager support (interactive mode only).

   Pager_Not_Found : exception;
   --  Raised by Set_Pager when the pager executable cannot be located on PATH.

   procedure Set_Pager (Cmd : String);
   --  Register an external pager command (e.g. "less -F" or "more").
   --  The first word is treated as the executable name and must be
   --  locatable on PATH; raises Pager_Not_Found otherwise.
   --  Has no effect unless interactive mode is active.

   procedure Flush_Pager_Buffer;
   --  Write accumulated console output to the external pager and clear
   --  the internal buffer.  In interactive mode with no external pager
   --  configured this resets the internal line counter.
   --  Always a no-op when the buffer is empty.

end SData_Core.IO;