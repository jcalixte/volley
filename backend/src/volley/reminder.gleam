import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import volley/ffvb.{type Match}
import volley/paris
import volley/store.{type Scope, Championships, WholeClub}

pub type Notification {
  Notification(title: String, body: String, url: String)
}

/// Unplayed matches with an opponent on `date`.
pub fn due(matches: List(Match), date: String) -> List(Match) {
  list.filter(matches, fn(match) {
    match.sets == "" && match.date == date && match.opponent != ""
  })
}

pub fn for_match(match: Match, address: Option(String)) -> Notification {
  let label = ffvb.competition_label(match)
  let title = case match.time {
    "" -> "Demain · " <> label
    time -> "Demain " <> time <> " · " <> label
  }
  let who = case match.at_home {
    True -> "🏠 contre "
    False -> "🚆 chez "
  }
  let venue = case match.venue {
    "" -> ""
    venue -> " · " <> venue
  }
  let where = case address {
    Some(address) -> ", " <> address
    None -> ""
  }
  Notification(
    title:,
    body: who <> match.opponent <> venue <> where,
    url: "/?equipe=" <> ffvb.competition_key(match),
  )
}

pub fn confirmation(
  scope: Scope,
  label: fn(String) -> String,
  next: Option(Match),
) -> Notification {
  let scope_label = case scope {
    WholeClub -> "Toutes les équipes"
    Championships(keys) -> keys |> list.map(label) |> string.join(" + ")
  }
  let tail = case next {
    Some(match) ->
      " · Prochain rappel : "
      <> paris.weekday(paris.add_days(match.date, -1))
      <> " 11:00 pour "
      <> match.opponent
    None -> " · Aucun match à venir pour l'instant."
  }
  Notification("Rappels activés", scope_label <> tail, "/")
}

pub fn season_over(season: String) -> Notification {
  Notification(
    "Nouvelle saison " <> season,
    "Réactivez vos rappels sur volley.apoena.dev.",
    "/",
  )
}

pub fn to_json(notification: Notification) -> String {
  json.object([
    #("title", json.string(notification.title)),
    #("body", json.string(notification.body)),
    #("url", json.string(notification.url)),
  ])
  |> json.to_string
}
