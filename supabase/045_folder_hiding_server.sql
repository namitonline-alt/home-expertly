-- 045 (applied 24 Dec 2026 as homezy_045_folder_hiding_server): a folder hidden from a person (people.hideT) is no longer sent to them.
-- hx_hid(home, member) = that member's hidden keys (empty for heads). hx_hidden(hid, col, doc, member) = true when the doc belongs to a hidden folder
-- and is not the member's own (by / who / cook / driver / to / named in for). One line added to hx_pull and hx_doc_vis: "and not hx_hidden(...)".
-- Keys: meds (meds, hcare, reports except bills), list (items), veh (vehicles), place (notes kind place), howto, food (meals), vac (cfg kind trip).
-- Roll back: remove that line from hx_pull and hx_doc_vis. Full text as applied is in the Supabase migration history.

-- 046 (applied 24 Dec 2026 as homezy_046_head_view_by_main): hx_hid now returns empty only for a main head, or for any head while the Home has no main head.
-- So a main head can choose what another head sees. Roll back: hx_hid as in 045 (empty for every head).
