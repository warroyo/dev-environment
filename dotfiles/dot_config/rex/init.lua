-- Managed by dev-environment (server role only). Rex reads this on the server
-- and `rex config reload` applies it.
--
-- Resume Claude Code conversations after a server restart, but only for
-- programs started under ~/workspace. Rex does not trust what a program says
-- about itself: it cross-checks the program's own resume report against these
-- rules (docs: Resume Rules), so this directory is the boundary of what a
-- restart may re-run. The built-in `claude` rule keeps its flags as they are.
--
-- `~` is accepted in `dir`; the docs use it ("~/code").
rex.set("resume.trust.claude.dir", "~/workspace")

-- Codex is deliberately left at the built-in default. Rex ships a rule for it
-- but Codex does not yet report anything to resume, so there is nothing to
-- configure; revisit when that changes.
