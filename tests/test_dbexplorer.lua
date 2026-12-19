-- DB Explorer data layer tests. A reproducible SQLite fixture is created with
-- the sqlite3 CLI (the same external tool the app uses).
local t = require("harness")
local dbmod = require("dbexplorer.db")

local fixture_db = require("db_fixture")

local function have_sqlite() return fixture_db.available() end

local function open_db(opts)
  opts = opts or {}
  opts.path = fixture_db.shared()
  return dbmod.new(opts)
end

t.describe("dbexplorer.db", function()
  t.it("parses quoted records exactly", function()
    local columns, rows = dbmod.parse_records(
      "'id','text','blob','none','real'\n1,'a\nb''c',X'00FF',NULL,-1.5\n")
    t.eq(columns[1], "id")
    t.eq(columns[5], "real")
    t.eq(#rows, 1)
    t.eq(rows[1][1].type, "number")
    t.eq(rows[1][1].value, 1)
    t.eq(rows[1][2].value, "a\nb'c")
    t.eq(rows[1][3].value, "\0\255")
    t.eq(rows[1][4].type, "null")
    t.eq(rows[1][5].value, -1.5)
  end)

  t.it("parses unistr() literals from modern sqlite -quote output", function()
    -- SQLite 3.47+ prints strings with control characters as unistr():
    --   unistr('line1\u000aline2')  and a literal backslash as \\
    local columns, rows = dbmod.parse_records(
      "'note','path'\nunistr('line1\\u000aline2'),unistr('back\\\\slash')\n")
    t.eq(columns[1], "note")
    t.eq(rows[1][1].type, "text")
    t.eq(rows[1][1].value, "line1\nline2")
    t.eq(rows[1][2].value, "back\\slash")
  end)

  t.it("parses empty output and headerless records", function()
    local columns, rows = dbmod.parse_records("")
    t.eq(#columns, 0)
    t.eq(#rows, 0)
    local _, second = dbmod.parse_records("1,'a'\n2,'b'\n", false)
    t.eq(#second, 2)
    t.eq(second[2][2].value, "b")
  end)

  t.it("quotes identifiers and literals", function()
    t.eq(dbmod.identifier('a"b'), '"a""b"')
    t.eq(dbmod.literal("it's"), "'it''s'")
  end)

  t.it("detects statements that return rows", function()
    t.ok(dbmod.returns_rows("SELECT 1"))
    t.ok(dbmod.returns_rows("  with x as (select 1) select * from x"))
    t.ok(dbmod.returns_rows("PRAGMA table_info(t)"))
    t.not_ok(dbmod.returns_rows("UPDATE t SET a = 1"))
    t.not_ok(dbmod.returns_rows("insert into t values (1)"))
  end)

  t.it("splits scripts and classifies read-only ones conservatively", function()
    t.eq(#dbmod.split_statements("SELECT 1; DROP TABLE x;"), 2)
    t.eq(#dbmod.split_statements("SELECT ';', \"a;b\"; -- ;\nSELECT 2"), 2)
    t.eq(#dbmod.split_statements("/* ; */ SELECT 1"), 1)
    t.eq(#dbmod.split_statements("   "), 0)
    t.ok(dbmod.readonly_script("SELECT 1"))
    t.ok(dbmod.readonly_script("  PRAGMA table_info(items); EXPLAIN SELECT 1;"))
    t.not_ok(dbmod.readonly_script("SELECT 1; DELETE FROM items"))
    t.not_ok(dbmod.readonly_script("WITH x AS (SELECT 1) DELETE FROM items"))
    t.not_ok(dbmod.readonly_script("PRAGMA journal_mode = WAL"))
    t.not_ok(dbmod.readonly_script("PRAGMA writable_schema = ON"))
    t.ok(dbmod.readonly_script("PRAGMA journal_mode"))
  end)

  t.it("opens a database and lists tables and views", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db()
    local objects
    db:open(function(err, result)
      t.eq(err, nil)
      objects = result
    end)
    t.eq(objects.objects, 4) -- 3 tables + 1 view
    local listed
    db:objects(function(err, result)
      t.eq(err, nil)
      listed = result
    end)
    t.eq(#listed.tables, 2)
    t.eq(listed.views[1], "item_view")
    local found = false
    for _, name in ipairs(listed.tables) do if name == "items" then found = true end end
    t.ok(found, "items table missing from the listing")
  end)

  t.it("reports column metadata", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local columns
    open_db():table_info("items", function(err, result) t.eq(err, nil); columns = result end)
    t.eq(#columns, 6)
    t.eq(columns[1].name, "id")
    t.eq(columns[1].pk, 1)
    t.eq(columns[2].name, "name")
    t.eq(columns[3].type, "TEXT")
  end)

  t.it("fetches a page with exact values", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local page
    open_db():page("items", { limit = 3, offset = 0 }, function(err, result)
      t.eq(err, nil)
      page = result
    end)
    t.eq(#page.rows, 3)
    t.eq(page.columns[1], "id")
    t.eq(page.columns[2], "name")
    t.eq(page.rows[1][1].value, 1)
    t.eq(page.rows[1][2].value, "alpha")
    t.eq(page.rows[1][5].value, "\0\255\16")
    t.eq(page.rows[2][2].value, "日本語")
    t.eq(page.rows[2][3].value, "line1\nline2")
    t.eq(page.rows[2][5].type, "null")
    t.eq(page.rows[3][4].value, -3.0)
  end)

  t.it("paginates, counts, filters and sorts", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db()
    local count
    db:count("items", "tag = 'bulk'", function(err, n) t.eq(err, nil); count = n end)
    t.eq(count, 996)
    local page
    db:page("items", { where = "tag = 'bulk'", order_by = "id", direction = "desc",
                       limit = 5, offset = 10 }, function(err, result)
      t.eq(err, nil)
      page = result
    end)
    t.eq(#page.rows, 5)
    t.eq(page.rows[1][1].value, 990) -- 1000 - 10
    t.eq(page.rows[5][1].value, 986)
    local last
    db:page("items", { limit = 10, offset = 995 }, function(err, result) last = result end)
    t.eq(#last.rows, 5)
  end)

  t.it("runs arbitrary queries and keeps column names", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local result
    open_db():query("SELECT i.id, count(*) AS n FROM items i JOIN items j ON j.tag = i.tag"
      .. " GROUP BY i.id ORDER BY i.id LIMIT 2;", function(err, r) t.eq(err, nil); result = r end)
    t.eq(result.columns[1], "id")
    t.eq(result.columns[2], "n")
    t.eq(#result.rows, 2)
  end)

  t.it("executes DML and reports the changed rows", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db{ readonly = false }
    local changed
    db:execute("UPDATE items SET name = 'changed' WHERE id = 1", function(err, result)
      t.eq(err, nil)
      changed = result.changes
    end)
    t.eq(changed, 1)
    db:execute("UPDATE items SET name = 'alpha' WHERE id = 1", function() end)
  end)

  t.it("reports SQL errors with the sqlite message", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local message
    open_db():query("SELECT * FROM no_such_table;", function(err) message = err end)
    t.ok(message, "expected an error")
    t.contains(message:lower(), "no such table")
  end)

  t.it("enforces read-only mode in the database itself", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db{ readonly = true }
    local err
    db:execute("DELETE FROM items WHERE id = 1", function(e) err = e end)
    t.ok(err, "the write should fail")
    t.contains(err:lower(), "readonly")
  end)

  t.it("handles identifiers with quotes, spaces, pipes and unicode", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local page
    open_db():page('weird "name"', { limit = 5 }, function(err, result)
      t.eq(err, nil)
      page = result
    end)
    t.eq(page.columns[1], "col one")
    t.eq(page.columns[2], "col|two")
    t.eq(page.rows[1][1].value, "value")
    t.eq(page.rows[1][2].value, 42)
  end)

  t.it("inspects the schema and its indexes", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local schema
    open_db():schema("items", function(err, result) t.eq(err, nil); schema = result end)
    t.contains(schema.sql, "CREATE TABLE items")
    t.ok(#schema.indexes >= 1)
    local named = false
    for _, index in ipairs(schema.indexes) do if index.name == "items_name" then named = true end end
    t.ok(named, "items_name index missing")
  end)

  t.it("exports csv, markdown, json and sql", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db()
    local dir = os.tmpname()
    os.remove(dir)

    local csv_path = dir .. "-out.csv"
    db:export("SELECT id, name FROM items WHERE id <= 3;", "csv", csv_path, function(err)
      t.eq(err, nil)
    end)
    local csv = io.open(csv_path, "rb"):read("*a")
    t.contains(csv, "1,alpha")
    t.contains(csv, "日本語")
    os.remove(csv_path)

    local md_path = dir .. "-out.md"
    db:export("SELECT id, name FROM items WHERE id <= 3;", "markdown", md_path, function(err)
      t.eq(err, nil)
    end)
    local md = io.open(md_path, "rb"):read("*a")
    t.contains(md, "| id | name |")
    t.contains(md, "| 2 | 日本語 |")
    os.remove(md_path)

    local json_path = dir .. "-out.json"
    db:export("SELECT id, name FROM items WHERE id = 2;", "json", json_path, function(err)
      t.eq(err, nil)
    end)
    local json = io.open(json_path, "rb"):read("*a")
    t.contains(json, '"name":"日本語"')
    os.remove(json_path)

    local sql_path = dir .. "-out.sql"
    db:export("SELECT id, data FROM items WHERE id = 3;", "sql", sql_path, function(err)
      t.eq(err, nil)
    end)
    local out = io.open(sql_path, "rb"):read("*a")
    t.contains(out, "INSERT INTO result VALUES (3, X'414243');")
    os.remove(sql_path)
  end)

  t.it("keeps read-only enforcement on streamed exports", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local db = open_db{ readonly = true }
    local before
    db:count("items", nil, function(_, n) before = n end)
    local path = os.tmpname()
    local err
    -- The export path used to drop -readonly: a write hidden after a SELECT
    -- would have run. It must fail and leave the table untouched.
    db:export("SELECT 1; DELETE FROM items WHERE id = 1;", "csv", path, function(e) err = e end)
    t.ok(err, "the write inside an export must fail")
    local after
    db:count("items", nil, function(_, n) after = n end)
    t.eq(after, before)
    os.remove(path)
  end)

  t.it("exports json with exact numbers, nulls and blobs", function()
    if not have_sqlite() then t.skip("sqlite3 CLI not installed") end
    local path = os.tmpname()
    open_db():export(
      "SELECT 9007199254740993 AS big, X'00FF' AS b, NULL AS n, 'a b' AS s;",
      "json", path, function(err) t.eq(err, nil) end)
    local content = io.open(path, "rb"):read("*a")
    t.contains(content, '"big":9007199254740993') -- not rounded through a float
    t.contains(content, [["b":"X'00ff'"]])
    t.contains(content, '"n":null')
    t.contains(content, '"s":"a b"')
    os.remove(path)
  end)

  t.it("reports a missing database file", function()
    local db = dbmod.new{ path = "/nonexistent/termlib-test.db" }
    local err
    db:open(function(e) err = e end)
    t.ok(err)
  end)

  t.it("reports a missing sqlite3 CLI", function()
    -- No fixture database: an empty readable file is enough, since the CLI
    -- check fails before any SQL runs. Requiring the fixture would make this
    -- test fail on hosts where sqlite3 is genuinely absent (the case it
    -- describes).
    local bogus = os.tmpname()
    local handle = assert(io.open(bogus, "w"))
    handle:close()
    local db = dbmod.new{ path = bogus, sqlite = "sqlite3-not-installed-xyz" }
    local err
    db:open(function(e) err = e end)
    os.remove(bogus)
    t.ok(err)
    t.contains(err, "sqlite3 CLI not found")
  end)
end)

-- remove the fixture at the end of the process
t.it("cleans the fixture", function()
  fixture_db.cleanup()
end)
