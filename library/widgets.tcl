# Public widget data comes from the host's immutable registration, never from
# arbitrary route URLs or credential-bearing properties of a generated widget.
proc ::ttrek::web::api_provider::selection {config props} {
    set routes [dict getdef $config routes {}]
    set id [dict getdef $props operation {}]
    if {$id eq {}} {return $routes}
    if {![dict exists $routes $id]} {return {}}
    dict create $id [dict get $routes $id]
}

# Quote example data for a POSIX shell, including literal single quotes.
proc ::ttrek::web::api_provider::shell_literal {text} {
    return "'[string map [list ' {'\''}] $text]'"
}

proc ::ttrek::web::api_provider::operations {config props request context} {
    set rows {}
    dict for {id route} [selection $config $props] {
        set operation [dict get $route operation]
        set url [dict get $config origin][dict get $route target]
        set example [dict get $route example]
        set method [dict get $route method]
        set command "curl --globoff --request $method [shell_literal $url]"
        if {$method eq "POST"} {
            append command " --header 'Content-Type: application/json'"
            if {[dict get $route keyed]} {
                append command { --header "Authorization: Bearer ${TTREK_API_KEY}"}
            }
            append command " --data-raw [shell_literal $example]"
        }
        lappend rows [list M [dict create id [list S $id] path [list S [dict get $route path]] \
            method [list S $method] fields [list L [dict getdef $route fields {}]] \
            summary [dict getdef $operation summary [list S $id]] description [dict getdef $operation description {S {}}] \
            example [list S $example] curl [list S $command] counter [list BOOL [dict get $route counter]]]]
    }
    set prefix [dict getdef $config prefix {}]
    dict create operations [list L $rows] specification [list S $prefix/openapi.json] stylesheet [list S $prefix/widgets.css]
}

proc ::ttrek::web::api_provider::try_request {config props request context} {
    set rows {}
    dict for {id route} [selection $config $props] {
        set base [dict getdef $config testerBase [dict get $config prefix]/try/]
        lappend rows [list M [dict create href [list S $base$id] \
            method [list S [dict get $route method]] path [list S [dict get $route path]]]]
    }
    dict create operations [list L $rows] stylesheet [list S [dict getdef $config prefix {}]/widgets.css]
}

proc ::ttrek::web::api_provider::keys_widget {config props request context} {
    dict for {id route} [dict getdef $config routes {}] {
        if {[dict get $route keyed]} {
            return [dict create owner_url [list S [dict getdef $config ownerURL {}]] \
                stylesheet [list S [dict get $config prefix]/widgets.css]]
        }
    }
    dict create owner_url {S {}}
}

# Generate exactly the public contract, with no handler names, SQL bindings,
# internal settings, storage identifiers or global authentication requirement.
proc ::ttrek::web::api_provider::openapi {config} {
    set paths {}
    set secured false
    dict for {id route} [dict get $config routes] {
        set operation [dict get $route operation]
        set method [string tolower [dict get $route method]]
        dict set operation operationId [list S $id]
        set responses {
            200 {M {description {S {Successful JSON response}}}}
            400 {M {description {S {Invalid request}}}}
            403 {M {description {S {Forbidden}}}}
            413 {M {description {S {Request or response too large}}}}
            429 {M {description {S {Too many requests}}}}
        }
        if {$method eq "get"} {
            set responses {200 {M {description {S {Successful response}}}} 400 {M {description {S {Invalid request}}}}}
        } elseif {[dict get $route keyed]} {
            set secured true
            dict set operation security {L {{M {bearerAuth {L {}}}}}}
            dict set responses 401 {M {description {S {Missing or invalid API key}}}}
        }
        dict set operation responses [list M $responses]
        set path [regsub -all {:([a-zA-Z_][a-zA-Z0-9_]*)} [dict get $route path] {{\1}}]
        dict set paths $path $method [list M $operation]
    }
    set paths [dict map {path operations} $paths {list M $operations}]
    set document [dict create openapi {S 3.1.0} info {M {title {S {Public API}} version {S 1}}} paths [list M $paths]]
    if {$secured} {
        dict set document components {M {securitySchemes {M {bearerAuth {M {type {S http} scheme {S bearer}}}}}}}
    }
    ::tjson::typed_to_json [list M $document]
}

# Register literal targets only. User input never selects a URL or a file.
proc ::ttrek::web::api_provider::register_tools {router config} {
    package require ttrek-web-widgets
    if {![dict size [dict get $config routes]]} {return}
    set prefix [dict get $config prefix]
    set command [list ::ttrek::web::api_provider::tool $config]
    $router add {GET HEAD} $prefix/openapi.json [list {*}$command openapi {}] -strict true
    $router add {GET HEAD} $prefix/tester.js [list {*}$command script {}] -strict true
    $router add {GET HEAD} $prefix/tester.css [list {*}$command style {}] -strict true
    $router add {GET HEAD} $prefix/widgets.css [list {*}$command widgets {}] -strict true
    dict for {id route} [dict get $config routes] {
        $router add {GET HEAD} $prefix/try/$id [list {*}$command tester $id] -strict true
    }
}

# A project can change revision between the document and its subresources.
# Bind the tester to the exact package assets served by this revision.
proc ::ttrek::web::api_provider::integrity {path} {
    package require thashlib 0.1.2
    set bytes [encoding convertto utf-8 [::ttrek::web::widgets::read_text $path]]
    return sha256-[binary encode base64 -maxlen 0 [::thashlib::sha256 $bytes]]
}

proc ::ttrek::web::api_provider::tool {config action id request context params} {
    set root [file join [::ttrek::web::core::directory ttrek-web-api-provider] templates]
    switch -- $action {
        openapi {
            set body [openapi $config]
            set type application/json
        }
        script {
            set body [::ttrek::web::widgets::read_text [file join $root tester.js]]
            set type {text/javascript; charset=utf-8}
        }
        style - widgets {
            set asset [expr {$action eq "style" ? "tester.css" : "widgets.css"}]
            set body [::ttrek::web::widgets::read_text [file join $root $asset]]
            set type {text/css; charset=utf-8}
        }
        tester {
            set route [dict get $config routes $id]
            set method [dict get $route method]
            set target [dict get $route [expr {$method eq "GET" ? "path" : "target"}]]
            set fields [dict create path [list S [dict get $route path]] target [list S $target] \
                method [list S $method] fields [list L [dict getdef $route fields {}]] \
                summary [dict getdef $route operation summary [list S $id]] \
                stylesheet [list S [dict get $config prefix]/tester.css] \
                script_hash [list S [integrity [file join $root tester.js]]] \
                style_hash [list S [integrity [file join $root tester.css]]] \
                example [list S [dict get $route example]] script [list S [dict get $config prefix]/tester.js] \
                keyed [list BOOL [dict get $route keyed]] live [list BOOL [dict get $config live]] \
                counter [list BOOL [dict get $route counter]]]
            set template [::ttrek::web::widgets::read_text [file join $root tester.html.jinja]]
            set body [::jinja2::render $template [::tjson::typed_to_json [list M $fields]]]
            set type {text/html; charset=utf-8}
        }
    }
    if {[dict get $request method] eq "HEAD"} {set body {}}
    set response [::ttrek::web::core::response 200 $body $type]
    if {$action eq "tester"} {
        dict set response apiTester true
        dict set response headers cross-origin-opener-policy same-origin
        dict set response headers x-frame-options DENY
    }
    return $response
}
