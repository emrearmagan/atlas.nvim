--# selene: allow(unused_variable, unscoped_variables, incorrect_standard_library_use)
rockspec_format = "3.0"
package = "atlas.nvim"
version = "scm-1"
source = {
	url = "git+https://github.com/emrearmagan/atlas.nvim",
}
description = {
	summary = "Review pull requests and manage issues without leaving your editor",
	homepage = "https://github.com/emrearmagan/atlas.nvim",
	license = "MIT",
}
dependencies = {
	"lua >= 5.1",
}
test_dependencies = {
	"nlua",
}
build = {
	type = "builtin",
	copy_directories = {
		"doc",
		"plugin",
	},
}
