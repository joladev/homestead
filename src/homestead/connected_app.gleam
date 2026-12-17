import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/duration.{type Duration}
import gleam/time/timestamp.{type Timestamp}
import homestead/active_session
import homestead/browser
import homestead/confirmation
import homestead/layout
import homestead/permission
import homestead/remote.{type Remote, Failed, Loaded, Loading}
import homestead/session.{type Departure, type Session}
import homestead/tranquil.{type ActiveSession, type ConnectedApp, type Problem}
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/event

pub opaque type Model {
  Model(
    session: Session,
    local_offset: Duration,
    now: Timestamp,
    apps: Remote(List(ConnectedApp)),
    action: Action,
    has_signed_out: Bool,
  )
}

type Action {
  Idle
  Confirming(target: Target)
  Working
  Refused(target: Target)
}

type Target {
  Choices(app: ConnectedApp)
  OneSession(session: ActiveSession)
}

pub fn init(
  session: Session,
  local_offset: Duration,
  now: Timestamp,
) -> #(Model, Effect(Message)) {
  #(
    Model(
      session:,
      local_offset:,
      now:,
      apps: Loading,
      action: Idle,
      has_signed_out: False,
    ),
    load(session),
  )
}

pub fn departure(model: Model) -> Option(Departure) {
  case model.has_signed_out {
    True -> Some(session.SignedOut)
    False -> None
  }
}

pub opaque type Message {
  ServerReturnedApps(result: Result(List(ConnectedApp), Problem))
  UserClicked(target: Target)
  UserCancelled(target: Target)
  UserConfirmed(target: Target)
  UserClickedSignOut
  ServerChangedApp(target: Target, result: Result(Nil, Problem))
  ServerSignedOut
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    ServerReturnedApps(result:) -> #(
      Model(
        ..model,
        apps: remote.from_result(result),
        action: case model.action {
          Working -> Idle
          Idle | Confirming(_) | Refused(_) -> model.action
        },
      ),
      effect.none(),
    )

    UserClicked(target:) -> #(
      Model(..model, action: Confirming(target:)),
      confirmation.focus_cancel(),
    )

    UserCancelled(target:) -> #(
      Model(..model, action: Idle),
      browser.focus(button_id(target)),
    )

    UserConfirmed(target:) -> #(
      Model(..model, action: Working),
      tranquil.perform(
        model.session,
        case target {
          Choices(app:) -> tranquil.forget_app_choices(app.client_id)
          OneSession(session:) -> tranquil.end_session(session.id)
        },
        ServerChangedApp(target, _),
      ),
    )

    UserClickedSignOut -> #(
      Model(..model, action: Working),
      sign_out(model.session),
    )

    ServerChangedApp(target: _, result: Ok(Nil)) -> #(
      model,
      load(model.session),
    )

    ServerChangedApp(target:, result: Error(_)) -> #(
      Model(..model, action: Refused(target:)),
      effect.none(),
    )

    ServerSignedOut -> #(Model(..model, has_signed_out: True), effect.none())
  }
}

fn button_id(target: Target) -> String {
  case target {
    Choices(app:) -> "forget-" <> app.client_id
    OneSession(session:) -> "end-" <> session.id
  }
}

fn load(session: Session) -> Effect(Message) {
  tranquil.load(session, tranquil.connected_apps(), ServerReturnedApps)
}

fn sign_out(session: Session) -> Effect(Message) {
  browser.await(fn() { session.end(session) }, fn(_) { ServerSignedOut })
}

pub fn view(model: Model) -> Element(Message) {
  layout.page([
    layout.title_section("apps", [
      case model.apps {
        Loading -> layout.block([layout.loading(3)])
        Failed(problem:) -> layout.block([layout.failure(problem)])
        Loaded(value: []) ->
          layout.block([
            layout.note("No apps are connected to your account.", []),
          ])
        Loaded(value: apps) ->
          layout.panels(
            list.map(apps, fn(app) { #(app.client_id, view_app(app, model)) }),
          )
      },
    ]),
  ])
}

fn view_app(app: ConnectedApp, model: Model) -> Element(Message) {
  layout.panel([
    layout.panel_heading(app.name, app.client_id),
    layout.group("Remembered choices", view_choices(app, model)),
    layout.group("Sessions", case app.sessions {
      [] -> [layout.note("No sessions", [])]
      [_, ..] -> [
        keyed.fragment(
          list.map(app.sessions, fn(session) {
            #(session.id, element.fragment(view_session(app, session, model)))
          }),
        ),
      ]
    }),
  ])
}

fn view_choices(app: ConnectedApp, model: Model) -> List(Element(Message)) {
  let target = Choices(app:)

  case app.remembered, model.action == Confirming(target:) {
    [], _ -> [layout.note("This app asks for your consent every time.", [])]

    [_, ..], True -> [
      confirmation.view(
        question: "Forget?",
        consequence: app.name <> " will ask for permission again.",
        accept: "Forget",
        on_cancel: UserCancelled(target),
        on_accept: UserConfirmed(target),
      ),
    ]

    [_, ..], False -> [
      layout.item(
        name: None,
        state: None,
        facts: [#("Scopes", permission.view(app.remembered))],
        actions: [button(target, "Forget", model)],
      ),
      ..refusal(model, target, "Clearing the remembered choices failed")
    ]
  }
}

fn view_session(
  app: ConnectedApp,
  session: ActiveSession,
  model: Model,
) -> List(Element(Message)) {
  let target = OneSession(session:)

  case model.action == Confirming(target:) {
    True -> [
      confirmation.view(
        question: "End?",
        consequence: app.name <> " will have to sign in again.",
        accept: "End session",
        on_cancel: UserCancelled(target),
        on_accept: UserConfirmed(target),
      ),
    ]

    False -> [
      layout.item(
        name: None,
        state: active_session.state(session),
        facts: active_session.facts(session, model.now, model.local_offset),
        actions: [
          case session.is_current {
            True ->
              html.button(
                [
                  attribute.class("action"),
                  attribute.disabled(model.action == Working),
                  event.on_click(UserClickedSignOut),
                ],
                [html.text("Sign out")],
              )
            False -> button(target, "End", model)
          },
        ],
      ),
      ..refusal(model, target, "Revoking the session failed")
    ]
  }
}

fn button(target: Target, label: String, model: Model) -> Element(Message) {
  html.button(
    [
      attribute.id(button_id(target)),
      attribute.class("action"),
      attribute.disabled(model.action == Working),
      event.on_click(UserClicked(target)),
    ],
    [html.text(label)],
  )
}

fn refusal(
  model: Model,
  target: Target,
  failure: String,
) -> List(Element(Message)) {
  case model.action == Refused(target:) {
    True -> [layout.problem(failure)]
    False -> []
  }
}
