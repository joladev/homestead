import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/set.{type Set}
import gleam/string
import homestead/layout
import homestead/read_only
import homestead/repository
import lustre/element.{type Element}
import lustre/element/html

pub type Preset {
  FullAccess
  ReadOnly
  PostOnly
}

pub const presets = [FullAccess, ReadOnly, PostOnly]

const granted_for_full_access = "transition:generic transition:chat.bsky"

const resources = [
  "transition", "account", "identity", "repo", "blob", "rpc", "include",
]

const resources_named_by_nsid = ["repo", "rpc", "include"]

type Resource {
  Resource(name: String, scopes: List(String))
}

type Scope {
  Scope(nsid: String, parameters: List(String))
}

pub fn label(preset: Preset) -> String {
  case preset {
    FullAccess -> "Full access"
    ReadOnly -> "Read only"
    PostOnly -> "Post only"
  }
}

pub fn scopes(preset: Preset) -> Option(String) {
  case preset {
    FullAccess -> None
    PostOnly -> Some("atproto repo:app.bsky.feed.post?action=create blob:*/*")
    ReadOnly -> {
      let methods =
        read_only.methods
        |> list.map(fn(method) { "lxm=" <> method })
        |> string.join("&")

      Some("atproto rpc?" <> methods <> "&aud=* account:status")
    }
  }
}

pub fn describe(granted: Option(String)) -> String {
  case matching(granted) {
    Ok(preset) -> label(preset)
    Error(Nil) -> "Custom"
  }
}

pub fn summarise(scopes: List(String)) -> String {
  case matching(Some(string.join(scopes, " "))) {
    Ok(preset) -> label(preset)
    Error(Nil) ->
      case list.map(by_resource(scopes), count) {
        [] -> "atproto"
        counted -> string.join(counted, " \u{00B7} ")
      }
  }
}

pub fn view(scopes: List(String)) -> Element(message) {
  layout.disclosure(
    fact: summarise(scopes),
    detail: list.map(by_resource(scopes), fn(resource) {
      layout.prompted_block(
        resource.name,
        case list.contains(resources_named_by_nsid, resource.name) {
          True -> view_by_owner(resource)
          False -> [
            layout.details_row([
              layout.code_lines(
                list.map(resource.scopes, fn(scope) {
                  html.span([], [html.text(scope)])
                }),
              ),
            ]),
          ]
        },
      )
    }),
  )
}

fn view_by_owner(resource: Resource) -> List(Element(message)) {
  let scopes =
    list.map(resource.scopes, fn(scope) {
      parse(string.drop_start(scope, string.length(resource.name) + 1))
    })

  list.map(scopes, fn(scope) { scope.nsid })
  |> list.unique
  |> repository.group_collections
  |> list.map(fn(group) {
    layout.row(
      tone: layout.Plain,
      name: group.owner,
      details: [
        layout.code_lines(
          list.map(group.collections, fn(collection) {
            html.span([], [
              layout.dim(collection.prefix),
              html.text(collection.name),
              layout.dim(parameters(scopes, collection.id)),
            ])
          }),
        ),
      ],
      actions: [],
    )
  })
}

fn parse(scope: String) -> Scope {
  case string.split_once(scope, "?") {
    Ok(#(nsid, query)) ->
      Scope(
        nsid:,
        parameters: string.split(query, "&")
          |> list.filter(fn(parameter) { parameter != "aud=*" }),
      )
    Error(Nil) -> Scope(nsid: scope, parameters: [])
  }
}

fn parameters(scopes: List(Scope), nsid: String) -> String {
  list.filter_map(scopes, fn(scope) {
    case scope.nsid == nsid, scope.parameters {
      True, [_, ..] -> Ok(" ?" <> string.join(scope.parameters, "&"))
      True, [] | False, _ -> Error(Nil)
    }
  })
  |> string.concat
}

fn by_resource(scopes: List(String)) -> List(Resource) {
  list.filter_map(resources, fn(name) {
    case list.filter(scopes, string.starts_with(_, name <> ":")) {
      [] -> Error(Nil)
      matching -> Ok(Resource(name:, scopes: matching))
    }
  })
}

fn count(resource: Resource) -> String {
  case resource.scopes {
    [_] -> resource.name
    _ -> resource.name <> " " <> int.to_string(list.length(resource.scopes))
  }
}

fn matching(granted: Option(String)) -> Result(Preset, Nil) {
  list.find(presets, fn(preset) {
    case granted, scopes(preset) {
      None, None -> True
      Some(granted), None -> same(granted, granted_for_full_access)
      Some(granted), Some(preset) -> same(granted, preset)
      None, Some(_) -> False
    }
  })
}

fn same(one: String, other: String) -> Bool {
  beyond_the_baseline(one) == beyond_the_baseline(other)
}

fn beyond_the_baseline(scopes: String) -> Set(String) {
  set.from_list(string.split(scopes, " ")) |> set.delete("atproto")
}
