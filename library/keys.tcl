# API credentials and aggregates are private to the trusted project connection.
# These tables are deliberately absent from app schema manifests and SQL Console.
namespace eval ::ttrek::web::api_provider::keys {
    variable perMinute 120
}

proc ::ttrek::web::api_provider::keys::exists {db name} {
    if {[::tpersist::db_dialect $db] eq "postgresql"} {
        set row [lindex [::tpersist::_raw $db {
            SELECT CAST(pg_catalog.to_regclass(:name) IS NOT NULL AS integer) AS present
        } [dict create name $name]] 0]
        return [dict get $row present]
    }
    expr {$name in [::tpersist::db_tables $db]}
}

# Serialize first provision on PostgreSQL. SQLite serializes schema changes.
proc ::ttrek::web::api_provider::keys::ensure {db name ddl} {
    if {[exists $db $name]} return
    if {[::tpersist::db_dialect $db] eq "postgresql"} {
        ::tpersist::_raw $db {
            SELECT pg_advisory_xact_lock(hashtextextended(current_schema() || :table_name, 7))
        } [dict create table_name $name]
    }
    ::tpersist::_raw $db $ddl
}

# One key authorizes one operation. Scope and expiry are authenticated along
# with the bearer secret under a separate, host-held Tink keyset.
proc ::ttrek::web::api_provider::keys::message {project environment route expires token} {
    encoding convertto utf-8 [list ttrek-api-v1 $project $environment $route $expires $token]
}

# The owner and operation must already be verified by the private Console.
# The issuance and revocation fields form an audit trail, including rotations.
proc ::ttrek::web::api_provider::keys::change {db mac project environment route actor action id days} {
    package require twebserver
    package require tink
    if {$actor eq {} || $route eq {} || $environment ni {live preview} || $action ni {issue rotate revoke} ||
        ($action eq "issue" ? $id ne {} : ![regexp {^[a-f0-9]{24}$} $id]) ||
        ($action ne "revoke" && (![regexp {^[1-9][0-9]{0,2}$} $days] || $days > 365))} {
        throw {TTREK DATA 400} {Invalid API key change.}
    }
    set now [clock seconds]
    set params [dict create project $project environment $environment route $route actor $actor now $now old_id $id]
    ::tpersist::db_transaction $db {
        ensure $db ttrek_api_keys {
            CREATE TABLE IF NOT EXISTS ttrek_api_keys (
                key_id TEXT PRIMARY KEY, project TEXT NOT NULL, environment TEXT NOT NULL,
                route TEXT NOT NULL, verifier TEXT NOT NULL, expires BIGINT NOT NULL,
                issued_at BIGINT NOT NULL, issued_by TEXT NOT NULL, replaces TEXT NOT NULL,
                revoked_at BIGINT NOT NULL DEFAULT 0, revoked_by TEXT NOT NULL DEFAULT '',
                last_used BIGINT NOT NULL DEFAULT 0, window_id BIGINT NOT NULL DEFAULT 0,
                calls INTEGER NOT NULL DEFAULT 0)
        }
        if {$action ne "issue"} {
            set updated [::tpersist::_raw $db {
                UPDATE ttrek_api_keys SET revoked_at=:now, revoked_by=:actor, verifier=''
                WHERE key_id=:old_id AND project=:project AND environment=:environment
                  AND route=:route AND revoked_at=0 AND expires>:now RETURNING key_id
            } $params]
            if {![llength $updated]} {
                throw {TTREK DATA 409} {This key is no longer active. Refresh the API tab.}
            }
            if {$action eq "revoke"} {return {}}
        }
        set id [binary encode hex [::twebserver::random_bytes 12]]
        set token "ttk_$id.[binary encode hex [::twebserver::random_bytes 32]]"
        set expires [expr {$now + 86400 * $days}]
        set tag [::tink::mac::compute $mac [message $project $environment $route $expires $token]]
        ::tpersist::_raw $db {
            INSERT INTO ttrek_api_keys (project, environment, route, key_id, verifier,
                expires, issued_at, issued_by, replaces)
            VALUES (:project, :environment, :route, :id, :verifier, :expires, :now, :actor, :old_id)
        } [dict merge $params [dict create id $id verifier [binary encode hex $tag] expires $expires]]
        return $token
    }
}

proc ::ttrek::web::api_provider::keys::verify {db mac project environment route authorization} {
    variable perMinute
    if {![regexp {^[Bb][Ee][Aa][Rr][Ee][Rr] (ttk_([0-9a-f]{24})\.[0-9a-f]{64})$} $authorization -> token id] ||
        ![exists $db ttrek_api_keys]} {return 401}
    set now [clock seconds]
    set params [dict create id $id project $project environment $environment now $now]
    set row [lindex [::tpersist::_raw $db {
        SELECT route, expires, verifier FROM ttrek_api_keys
        WHERE key_id=:id AND project=:project AND environment=:environment AND revoked_at=0 AND expires>:now
    } $params] 0]
    if {$row eq {}} {return 401}
    set data [message $project $environment [dict get $row route] [dict get $row expires] $token]
    if {![::tink::mac::verify $mac [binary decode hex -strict [dict get $row verifier]] $data]} {return 401}
    if {[dict get $row route] ne $route} {return 403}
    # Recheck revocation under the update lock. Cap the count at limit + 1.
    dict set params bucket [expr {$now / 60}]
    dict set params quota $perMinute
    set used [::tpersist::_raw $db {
        UPDATE ttrek_api_keys SET
          calls=CASE WHEN window_id<>:bucket THEN 1 WHEN calls<=:quota THEN calls+1 ELSE calls END,
          last_used=CASE WHEN window_id<>:bucket OR calls<:quota THEN :now ELSE last_used END,
          window_id=:bucket
        WHERE key_id=:id AND project=:project AND environment=:environment AND revoked_at=0 AND expires>:now
        RETURNING calls
    } $params]
    if {![llength $used]} {return 401}
    expr {[dict get [lindex $used 0] calls] > $perMinute ? 429 : 200}
}

proc ::ttrek::web::api_provider::keys::listing {db project environment route} {
    if {![exists $db ttrek_api_keys]} {return {}}
    ::tpersist::_raw $db {
        SELECT key_id, expires, issued_at, replaces, revoked_at, last_used FROM ttrek_api_keys
        WHERE project=:project AND environment=:environment AND route=:route
        ORDER BY issued_at DESC, key_id ASC
    } [dict create project $project environment $environment route $route]
}

proc ::ttrek::web::api_provider::keys::record {db project route table outcome count} {
    if {$outcome ni {committed discarded denied failed} || ![string is integer -strict $count] || $count < 1} {
        error "Invalid API counter outcome"
    }
    # Keep the catalog read out of the atomic upsert. Otherwise concurrent
    # SQLite transactions can deadlock on their read-to-write lock upgrade.
    if {![exists $db ttrek_api_metrics]} {
        ::tpersist::db_transaction $db {
            ensure $db ttrek_api_metrics {
                CREATE TABLE IF NOT EXISTS ttrek_api_metrics (
                    project TEXT NOT NULL, route TEXT NOT NULL, target TEXT NOT NULL,
                    outcome TEXT NOT NULL, total BIGINT NOT NULL,
                    PRIMARY KEY (project, route, target, outcome))
            }
        }
    }
    ::tpersist::_raw $db {
        INSERT INTO ttrek_api_metrics (project, route, target, outcome, total)
        VALUES (:project, :route, :target, :outcome, :total)
        ON CONFLICT (project, route, target, outcome)
        DO UPDATE SET total=ttrek_api_metrics.total+excluded.total
    } [dict create project $project route $route target $table outcome $outcome total $count]
}

proc ::ttrek::web::api_provider::keys::outcomes {db project route table} {
    set totals {committed 0 discarded 0 denied 0 failed 0}
    if {[exists $db ttrek_api_metrics]} {
        foreach row [::tpersist::_raw $db {
            SELECT outcome, total FROM ttrek_api_metrics
            WHERE project=:project AND route=:route AND target=:target
        } [dict create project $project route $route target $table]] {
            dict set totals [dict get $row outcome] [dict get $row total]
        }
    }
    return $totals
}
