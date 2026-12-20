import gleam/http
import gleam/http/request
import volley/ffvb

pub fn request_names_volley_as_its_user_agent_test() {
  let req =
    ffvb.request(http.Post, "/ffvbapp/resu/vbspo_calendrier_export_club.php")
  assert request.get_header(req, "user-agent") == Ok(ffvb.user_agent)
  assert req.host == "www.ffvbbeach.org"
  assert req.scheme == http.Https
  assert req.method == http.Post
}
