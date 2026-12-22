-- an error inside the xpcall message handler is reported, not propagated
print(xpcall(function() error("boom") end, function(e) error("handler") end))
-- the handler still runs normally when it does not fail
print(xpcall(function() error("boom") end, function(e) return "handled: " .. e end))
