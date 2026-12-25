package ifneeded ttrek-web-api-provider::manifest 0.1.1 [list apply {{dir} {
    package require ttrek-web-core 0.3.3
    ::ttrek::web::core::register ttrek-web-api-provider $dir
    package provide ttrek-web-api-provider::manifest 0.1.1
}} $dir]
package ifneeded ttrek-web-api-provider 0.1.1 [list source [file join $dir library provider.tcl]]
package ifneeded ttrek-web-api-provider::handler 1.0 [list apply {{} {
    package require -exact ttrek-web-api-provider 0.1.1
    package provide ttrek-web-api-provider::handler 1.0
}}]
