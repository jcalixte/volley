import gleam/option.{None, Some}
import volley/ffvb.{type Match, Match}
import volley/reminder.{Notification}
import volley/store.{Championships, WholeClub}

fn match() -> Match {
  Match(
    code: "2MB001",
    poule: "2MB",
    entity: "ABCCS",
    round: "01",
    date: "2026-12-05",
    time: "16:00",
    team: "VIE AU GRAND AIR DE ST MAUR",
    opponent: "PARIS VOLLEY CLUB",
    opponent_code: "0751234",
    at_home: True,
    venue: "BROSSOLETTE",
    sets: "",
    score: "",
    referees: [],
  )
}

pub fn home_reminder_test() {
  let assert Notification(
    "Demain 16:00 · Nationale 2 Masculine · Poule B",
    "🏠 contre PARIS VOLLEY CLUB · BROSSOLETTE, 12 avenue X, 94100 Saint-Maur",
    "/?equipe=2MB",
  ) = reminder.for_match(match(), Some("12 avenue X, 94100 Saint-Maur"))
}

pub fn away_reminder_without_address_test() {
  let away = Match(..match(), at_home: False, venue: "PALAIS DES SPORTS")
  let assert Notification(_, "🚆 chez PARIS VOLLEY CLUB · PALAIS DES SPORTS", _) =
    reminder.for_match(away, None)
}

pub fn reminder_without_time_test() {
  let assert Notification("Demain · Nationale 2 Masculine · Poule B", _, _) =
    reminder.for_match(Match(..match(), time: ""), None)
}

pub fn due_skips_byes_and_played_test() {
  let normal = match()
  let bye = Match(..match(), opponent: "")
  let played = Match(..match(), sets: "3/1")
  let other = Match(..match(), date: "2026-12-06")
  let assert [only] = reminder.due([normal, bye, played, other], "2026-12-05")
  let assert True = only == normal
}

pub fn confirmation_test() {
  let label = fn(_) { "Nationale 2 Masculine · Poule B" }
  let assert Notification(
    "Rappels activés",
    "Nationale 2 Masculine · Poule B · Prochain rappel : vendredi 11:00 pour PARIS VOLLEY CLUB",
    "/",
  ) = reminder.confirmation(Championships(["2MB"]), label, Some(match()))
  let assert Notification(
    _,
    "Toutes les équipes · Aucun match à venir pour l'instant.",
    "/",
  ) = reminder.confirmation(WholeClub, label, None)
}

pub fn season_over_and_json_test() {
  let n = reminder.season_over("2027-2028")
  let assert Notification("Nouvelle saison 2027-2028", _, "/") = n
  let assert "{\"title\":\"Nouvelle saison 2027-2028\",\"body\":\"Réactivez vos rappels sur volley.apoena.dev.\",\"url\":\"/\"}" =
    reminder.to_json(n)
}
