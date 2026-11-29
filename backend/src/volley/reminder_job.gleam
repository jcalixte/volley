//// Sends each match reminder once, from 11:00 Paris time the day before.

import gleam/bool
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/timestamp.{type Timestamp}
import sqlight
import volley/ffvb.{type Match}
import volley/incidents
import volley/paris
import volley/reminder
import volley/store.{Championships, Subscription, WholeClub}
import volley/webpush

pub type Deps {
  Deps(
    db: sqlight.Connection,
    /// `True` refreshes from FFVB whatever the cache's age.
    matches: fn(Bool) -> List(Match),
    address: fn(Match) -> Option(String),
    send: fn(webpush.Target, String) -> webpush.Outcome,
  )
}

/// `due` counts the (match, subscriber) pairs still unsent this tick.
pub type Summary {
  Summary(due: Int, sent: Int, gone: Int, failed: Int)
}

const nothing = Summary(due: 0, sent: 0, gone: 0, failed: 0)

/// 11:00 to 20:00, in minutes since Paris midnight.
pub fn in_window(minutes: Int) -> Bool {
  minutes >= 660 && minutes < 1200
}

/// `refreshed_on` is the Paris date of the last forced FFVB refresh, threaded
/// from one tick to the next: a send that keeps failing must not refetch the
/// calendar every 5 minutes. Returns the date to pass to the next tick.
pub fn tick(
  deps: Deps,
  now: Timestamp,
  refreshed_on: Option(String),
) -> #(Summary, Option(String)) {
  let #(today, minutes) = paris.local(now)
  use <- bool.guard(!in_window(minutes), #(nothing, refreshed_on))
  let tomorrow = paris.add_days(today, 1)

  // A quiet day costs no FFVB request: only refresh when a send is due, and
  // at most once a day.
  let cached = deps.matches(False)
  let #(summary, refreshed_on) = case has_unsent(deps, cached, tomorrow) {
    False -> #(nothing, refreshed_on)
    True -> {
      let #(matches, refreshed_on) = case refreshed_on == Some(today) {
        True -> #(cached, refreshed_on)
        False -> #(deps.matches(True), Some(today))
      }
      let #(summary, first_failure) =
        reminder.due(matches, tomorrow)
        |> list.fold(#(nothing, None), fn(acc, match) {
          send_match(deps, match, acc)
        })
      record_failures(summary, first_failure)
      #(summary, refreshed_on)
    }
  }
  store.prune_sent(deps.db, paris.add_days(today, -7))
  #(summary, refreshed_on)
}

/// One line per tick, not per subscriber: a changed VAPID key fails them all.
fn record_failures(summary: Summary, first_failure: Option(String)) -> Nil {
  case first_failure {
    None -> Nil
    Some(reason) ->
      incidents.record(
        document: "push reminders",
        served: "retry next tick",
        reason: int.to_string(summary.failed) <> " failed, first: " <> reason,
      )
  }
}

fn has_unsent(deps: Deps, matches: List(Match), date: String) -> Bool {
  reminder.due(matches, date)
  |> list.any(fn(match) { unsent(deps, match) != [] })
}

/// Read per match, so a subscription found gone is not tried again.
fn unsent(deps: Deps, match: Match) -> List(store.Subscription) {
  store.covering(deps.db, ffvb.competition_key(match))
  |> list.filter(fn(subscription) {
    !store.was_sent(
      deps.db,
      match.code,
      match.date,
      subscription.target.endpoint,
    )
  })
}

fn send_match(
  deps: Deps,
  match: Match,
  acc: #(Summary, Option(String)),
) -> #(Summary, Option(String)) {
  let payload =
    reminder.for_match(match, deps.address(match)) |> reminder.to_json
  use #(summary, first_failure), subscription <- list.fold(
    unsent(deps, match),
    acc,
  )
  let endpoint = subscription.target.endpoint
  let summary = Summary(..summary, due: summary.due + 1)
  case deps.send(subscription.target, payload) {
    webpush.Delivered -> {
      store.mark_sent(deps.db, match.code, match.date, endpoint)
      #(Summary(..summary, sent: summary.sent + 1), first_failure)
    }
    webpush.Gone -> {
      store.delete(deps.db, endpoint)
      #(Summary(..summary, gone: summary.gone + 1), first_failure)
    }
    webpush.Failed(reason) -> #(
      Summary(..summary, failed: summary.failed + 1),
      option.or(first_failure, Some(reason)),
    )
  }
}

/// Championship keys change from one season to the next; the whole club
/// does not.
pub fn roll_season(deps: Deps, season: String) -> Nil {
  let payload = reminder.season_over(season) |> reminder.to_json
  store.all(deps.db)
  |> list.filter(fn(subscription) { subscription.season != season })
  |> list.each(fn(subscription) {
    case subscription.scope {
      Championships(_) -> {
        deps.send(subscription.target, payload)
        store.delete(deps.db, subscription.target.endpoint)
      }
      WholeClub -> {
        let _ = store.upsert(deps.db, Subscription(..subscription, season:))
        Nil
      }
    }
  })
}
