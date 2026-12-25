# Accept the same unique targets as db_increment, with exactly one possible key.
proc ::ttrek::web::api_provider::counter {definitions table} {
    if {$table in [dict getdef $definitions memberWriteProtectedTables {}]} {
        error "Member-protected table $table cannot receive API increments"
    }
    set schema [dict get $definitions tables $table]
    set columns [dict get $schema columns]
    if {[dict getdef $columns id type {}] ne "integer" || ![dict getdef $columns id primary_key false] ||
        ![dict getdef $columns id auto_increment false]} {
        error "API counter table $table needs an auto-increment primary key named id"
    }
    set targets [dict getdef $schema unique {}]
    dict for {name field} $columns {
        if {[dict getdef $field unique false]} {lappend targets [list $name]}
    }
    dict for {name index} [dict getdef $definitions indexes {}] {
        if {[dict get $index table name] eq $table && [dict getdef $index unique false]} {
            lappend targets [dict get $index columns]
        }
    }
    set keys [lindex $targets 0]
    if {[llength $targets] != 1 || ![llength $keys] || "id" in $keys} {
        error "API counter table $table needs exactly one unique key besides id"
    }
    set fields [dict remove $columns id {*}$keys]
    if {[dict size $fields] != 1} {error "API counter table $table needs a single remaining column"}
    set column [lindex [dict keys $fields] 0]
    set field [dict get $fields $column]
    if {[dict get $field type] ni {integer bigint} || ![dict getdef $field not_null false] ||
        [dict getdef $field default node {}] ne "value" || [dict get $field default value] != 0} {
        error "API counter $table.$column needs a non-null integer or bigint defaulting to zero"
    }
    set grant [dict create table $table keys $keys column $column]
    foreach name $keys {
        set field [dict get $columns $name]
        set type [dict get $field type]
        if {![dict getdef $field not_null false] || $type ni {integer bigint varchar boolean date timestamp}} {
            error "API counter key $table.$name needs a non-null integer, bigint, varchar, boolean, date or timestamp"
        }
        if {$type eq "varchar"} {
            set type text
            dict set grant lengths $name [dict get $field length]
        }
        dict set grant types $name $type
    }
    dict set grant types $column [dict get $fields $column type]
    return $grant
}

# Use one portable representation for SQL equality and per-request deduplication.
proc ::ttrek::web::api_provider::key_value {grant name value} {
    set type [dict get $grant types $name]
    switch -- $type {
        integer - bigint {
            if {[string length $value] > 20 || ![regexp {^-?(0|[1-9][0-9]*)$} $value] ||
                $value < -9223372036854775808 || $value > 9223372036854775807 ||
                ($type eq "integer" && ($value < -2147483648 || $value > 2147483647))} {error "Invalid integer"}
            return [expr {$value + 0}]
        }
        boolean {
            if {![string is boolean -strict $value]} {error "Invalid boolean"}
            return [expr {bool($value)}]
        }
        text {
            if {[string length $value] > [dict get $grant lengths $name] ||
                [string first \x00 $value] >= 0} {error "Invalid string"}
        }
        date - timestamp {
            set fmt [expr {$type eq "date" ? "%Y-%m-%d" : "%Y-%m-%d %H:%M:%S"}]
            if {[string length $value] > 19 ||
                [clock format [clock scan $value -format $fmt -gmt 1] -format $fmt -gmt 1] ne $value} {
                error "Invalid date or timestamp"
            }
        }
        default {error "Invalid counter key type"}
    }
    return $value
}

oo::class create ::ttrek::web::api_provider::Queue {
    variable grant pending rejected
    constructor {counter} {
        if {![llength [dict get $counter keys]]} {error "Missing API counter grant"}
        set grant $counter
        set pending {}
        set rejected 0
    }

    # Never include app-supplied values in diagnostics.
    method invoke {args} {
        try {
            if {[llength $args] != 2 || [lindex $args 0] ne "increment"} {error "Expected increment"}
            set input [lindex $args 1]
            set names [dict get $grant keys]
            if {[llength $input] != 2 * [llength $names]} {error "Invalid counter key"}
            set key {}
            foreach name $names {
                dict set key $name [::ttrek::web::api_provider::key_value $grant $name [dict get $input $name]]
            }
        } on error {} {
            incr rejected
            throw {TTREK DATA 400} "Expected api_provider increment with the declared counter key fields and types"
        }
        if {![dict exists $pending $key] && [dict size $pending] >= 64} {
            incr rejected
            throw {TTREK DATA 429} "An API request can queue at most 64 distinct counter keys"
        }
        dict set pending $key 1
        return 1
    }

    method entries {} {lsort [dict keys $pending]}
    method denied {} {return $rejected}
}
