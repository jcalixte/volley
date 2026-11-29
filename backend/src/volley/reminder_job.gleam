//// Sends each match reminder once, from 11:00 Paris time the day before.

import gleam/bool
import gleam/list
import gleam/option.{type Option}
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

pub fn tick(deps: Deps, now: Timestamp) -> Summary {
  let #(today, minutes) = paris.local(now)
  use <- bool.guard(!in_window(minutes), nothing)
  let tomorrow = paris.add_days(today, 1)

  // A quiet day costs no FFVB request: only refresh when a send is due.
  let summary = case has_unsent(deps, deps.matches(False), tomorrow) {
    False -> nothing
    True ->
      reminder.due(deps.matches(True), tomorrow)
      |> list.fold(nothing, fn(summary, match) {
        send_match(deps, match, summary)
      })
  }
  store.prune_sent(deps.db, paris.add_days(today, -7))
  summary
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

fn send_match(deps: Deps, match: Match, summary: Summary) -> Summary {
  let payload =
    reminder.for_match(match, deps.address(match)) |> reminder.to_json
  use summary, subscription <- list.fold(unsent(deps, match), summary)
  let endpoint = subscription.target.endpoint
  let summary = Summary(..summary, due: summary.due + 1)
  case deps.send(subscription.target, payload) {
    webpush.Delivered -> {
      store.mark_sent(deps.db, match.code, match.date, endpoint)
      Summary(..summary, sent: summary.sent + 1)
    }
    webpush.Gone -> {
      store.delete(deps.db, endpoint)
      Summary(..summary, gone: summary.gone + 1)
    }
    webpush.Failed(reason) -> {
      incidents.record(
        document: "push " <> match.code,
        served: "retry next tick",
        reason:,
      )
      Summary(..summary, failed: summary.failed + 1)
    }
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
