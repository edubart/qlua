package.path = "../_vendor/inspect/?.lua;" .. package.path
dofile("../_vendor/busted.lua"){
  "../_vendor/inspect/inspect_spec.lua",
}
