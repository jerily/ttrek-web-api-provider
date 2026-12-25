package require -exact ttrek-web-api-provider::manifest 0.1.1

namespace eval ::ttrek::web::api_provider {}
source [file join [file dirname [info script]] counters.tcl]
source [file join [file dirname [info script]] keys.tcl]
source [file join [file dirname [info script]] widgets.tcl]

# The mount supplies optional widgets. The host owns the verified POST dispatcher.
proc ::ttrek::web::api_provider::mount {router context} {
    ::ttrek::web::core::options {-prefix /developer -config {}} {*}[::ttrek::web::core::mount_options $context]
    set service {}
    if {[namespace which -command ::host::api_widget_config] ne {}} {
        set service [::host::api_widget_config [dict get $context app]]
    }
    return [dict create service $service]
}

# Only a trusted request binding supplies a queue. The worker cannot choose a target.
proc ::ttrek::web::api_provider::safe_interp_api_provider {prefix queue args} {
    if {![info object isa typeof $queue ::ttrek::web::api_provider::Queue]} {
        throw {TTREK DATA 403} "No API counter grant"
    }
    $queue invoke {*}$args
}

proc ::ttrek::web::api_provider::items {settings name} {
    set values [string trim [dict getdef $settings $name {}]]
    set seen {}
    foreach part [split $values ,] {
        set token [string trim $part]
        if {$token eq {} || [dict exists $seen $token]} {
            error "Empty or repeated API provider entry in $name"
        }
        dict set seen $token 1
    }
    dict keys $seen
}

# Resolve app route IDs only after the mount's JSON and INI settings have merged.
proc ::ttrek::web::api_provider::compile {settings routes definitions projectTables} {
    set posts {}
    foreach route $routes {
        if {[dict get $route method] ne "POST"} {continue}
        set id [dict get $route id]
        if {[dict exists $posts $id]} {error "Duplicate API POST route $id"}
        dict set posts $id $route
    }
    set reads [items $settings reads]
    foreach table $reads {
        if {$table ni $projectTables} {error "Unknown API read table $table"}
    }
    set bindings {}
    foreach setting {routes keyed_routes} {
        foreach id [items $settings $setting] {
            if {![dict exists $posts $id]} {error "Expected an existing API POST route $id"}
            if {[dict exists $bindings $id]} {error "API route $id cannot be both keyed and anonymous"}
            set route [dict get $posts $id]
            if {[string first : [dict get $route path]] >= 0 || ![dict exists $route operation_file] ||
                [dict get $route access] ne {} || [dict exists $route capabilities]} {
                error "API route $id requires a literal public POST with operations.POST and no capabilities"
            }
            dict set bindings $id [dict create id $id keyed [expr {$setting eq "keyed_routes"}] reads $reads counter {}]
        }
    }
    foreach pair [items $settings counters] {
        if {![regexp {^([a-z][a-z0-9._-]*):([a-z][a-z0-9_]*)$} $pair -> id table]} {
            error "Expected route-id:table in API provider counters"
        }
        if {![dict exists $bindings $id]} {error "Counter requires a registered API route $id"}
        if {[dict get $bindings $id counter] ne {}} {error "Only one counter is allowed per API route $id"}
        if {$table ni $projectTables} {error "Expected a project counter table for API route $id"}
        dict set bindings $id counter [counter $definitions $table]
    }
    return $bindings
}

# Documentation metadata only. Keep the POST grant map and the GET list
# separate even when a project route implements both methods.
proc ::ttrek::web::api_provider::compile_gets {settings routes posts} {
    set gets {}
    foreach route $routes {
        if {[dict get $route method] eq "GET"} {
            dict set gets [dict get $route id] $route
        }
    }
    set selected {}
    foreach id [items $settings get_routes] {
        if {![dict exists $gets $id] || [dict get $gets $id access] ne {}} {
            error "Expected an existing public GET route for get_routes: $id"
        }
        if {[dict exists $posts $id]} {
            error "Use separate route IDs to document both GET and POST for $id"
        }
        dict set selected $id [dict create id $id summary [dict get $gets $id summary]]
    }
    return $selected
}

package provide ttrek-web-api-provider 0.1.1
