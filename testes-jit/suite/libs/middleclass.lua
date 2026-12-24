package.path = "../_vendor/middleclass/?.lua;" .. package.path
dofile("../_vendor/busted.lua"){
  "../_vendor/middleclass/classes_spec.lua",
  "../_vendor/middleclass/class_spec.lua",
  "../_vendor/middleclass/default_methods_spec.lua",
  "../_vendor/middleclass/instances_spec.lua",
  "../_vendor/middleclass/metamethods_spec.lua",
  "../_vendor/middleclass/mixins_spec.lua",
}
