package.path = "../_vendor/argparse/?.lua;" .. package.path
dofile("../_vendor/busted.lua"){
  "../_vendor/argparse/help_spec.lua",
  "../_vendor/argparse/mutex_spec.lua",
  "../_vendor/argparse/options_spec.lua",
  "../_vendor/argparse/tip_spec.lua",
  "../_vendor/argparse/usage_spec.lua",
}
