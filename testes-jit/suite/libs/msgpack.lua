-- lua-MessagePack (string.pack and unpack): its tests
package.path = "../_vendor/msgpack/?.lua;../_vendor/harness/?.lua;" .. package.path
package.preload["Test.Assertion"] = function() return dofile "../_vendor/harness/test_assertion.lua" end
for _, f in ipairs{"01-spectest", "02-except", "03-edge", "04-cover"} do
  package.loaded["Test.Assertion"] = nil
  print("# " .. f, pcall(dofile, "../_vendor/msgpack/" .. f .. ".lua"))
end
