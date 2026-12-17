import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/time/duration.{type Duration}
import gleam/time/timestamp.{type Timestamp}
import homestead/browser
import homestead/confirmation
import homestead/date
import homestead/layout
import homestead/permission
import homestead/remote.{type Remote, Failed, Loaded, Loading}
import homestead/session.{type Departure, type Session}
import homestead/tranquil.{type ActiveSession, type Problem}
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
    sessions: Remote(List(ActiveSession)),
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
  OneSession(session: ActiveSession)
  OtherSessions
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
      sessions: Loading,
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
  ServerReturnedSessions(result: Result(List(ActiveSession), Problem))
  UserClickedEnd(target: Target)
  UserCancelledEnd(target: Target)
  UserConfirmedEnd(target: Target)
  UserClickedSignOut
  ServerEndedSessions(target: Target, result: Result(Nil, Problem))
  ServerSignedOut
}

pub fn update(model: Model, message: Message) -> #(Model, Effect(Message)) {
  case message {
    ServerReturnedSessions(result:) -> #(
      Model(
        ..model,
        sessions: remote.from_result(result),
        action: case model.action {
          Working -> Idle
          Idle | Confirming(_) | Refused(_) -> model.action
        },
      ),
      effect.none(),
    )

    UserClickedEnd(target:) -> #(
      Model(..model, action: Confirming(target:)),
      confirmation.focus_cancel(),
    )

    UserCancelledEnd(target:) -> #(
      Model(..model, action: Idle),
      browser.focus(end_button_id(target)),
    )

    UserConfirmedEnd(target:) -> #(
      Model(..model, action: Working),
      tranquil.perform(
        model.session,
        case target {
          OneSession(session:) -> tranquil.end_session(session.id)
          OtherSessions -> tranquil.end_other_sessions()
        },
        ServerEndedSessions(target, _),
      ),
    )

    UserClickedSignOut -> #(
      Model(..model, action: Working),
      sign_out(model.session),
    )

    ServerEndedSessions(target: _, result: Ok(Nil)) -> #(
      model,
      load(model.session),
    )

    ServerEndedSessions(target:, result: Error(_)) -> #(
      Model(..model, action: Refused(target:)),
      effect.none(),
    )

    ServerSignedOut -> #(Model(..model, has_signed_out: True), effect.none())
  }
}

fn end_button_id(target: Target) -> String {
  case target {
    OneSession(session:) -> "end-" <> session.id
    OtherSessions -> "end-others"
  }
}

fn load(session: Session) -> Effect(Message) {
  tranquil.load(session, tranquil.sessions(), ServerReturnedSessions)
}

fn sign_out(session: Session) -> Effect(Message) {
  browser.await(fn() { session.end(session) }, fn(_) { ServerSignedOut })
}

pub fn state(session: ActiveSession) -> Option(String) {
  case session.is_current {
    True -> Some("This session")
    False -> None
  }
}

pub fn facts(
  session: ActiveSession,
  now: Timestamp,
  local_offset: Duration,
) -> List(#(String, Element(message))) {
  [
    #("Created", html.text(date.describe_age(session.created, now))),
    #("Expires", html.text(date.describe(session.expires, local_offset))),
    ..case session.scopes {
      Some(scopes) -> [#("Scopes", permission.view(scopes))]
      None -> []
    }
  ]
}

pub fn view(model: Model) -> Element(Message) {
  layout.page([
    layout.title_section("sessions", [
      case model.sessions {
        Loading -> layout.block([layout.loading(3)])
        Failed(problem:) -> layout.block([layout.failure(problem)])
        Loaded(value: sessions) ->
          layout.panels([
            #(
              "sessions",
              layout.panel([layout.block(view_sessions(sessions, model))]),
            ),
          ])
      },
    ]),
  ])
}

fn view_sessions(
  sessions: List(ActiveSession),
  model: Model,
) -> List(Element(Message)) {
  let #(current, others) =
    list.partition(sessions, fn(session) { session.is_current })
  let listed = list.append(current, others)

  list.flatten([
    case listed {
      [] -> [layout.note("No sessions", [])]
      [_, ..] -> [
        keyed.fragment(
          list.map(listed, fn(session) {
            #(session.id, view_session(session, model))
          }),
        ),
      ]
    },
    case listed, model.action {
      [_, _, ..], Confirming(target: OtherSessions) -> [
        confirmation.view(
          question: "End all?",
          consequence: "They will have to sign in again.",
          accept: "End all sessions",
          on_cancel: UserCancelledEnd(OtherSessions),
          on_accept: UserConfirmedEnd(OtherSessions),
        ),
      ]
      [_, _, ..], Idle
      | [_, _, ..], Working
      | [_, _, ..], Refused(_)
      | [_, _, ..], Confirming(target: OneSession(_))
      -> [
        layout.actions_row([
          html.button(
            [
              attribute.id(end_button_id(OtherSessions)),
              attribute.class("action"),
              attribute.disabled(model.action == Working),
              event.on_click(UserClickedEnd(OtherSessions)),
            ],
            [html.text("End all sessions")],
          ),
        ]),
      ]
      [], _ | [_], _ -> []
    },
    case model.action {
      Refused(target: OneSession(_)) -> [
        layout.problem("Revoking the session failed"),
      ]
      Refused(target: OtherSessions) -> [
        layout.problem("Revoking the sessions failed"),
      ]
      Idle | Confirming(_) | Working -> []
    },
  ])
}

fn view_session(session: ActiveSession, model: Model) -> Element(Message) {
  let target = OneSession(session:)
  let name = option.unwrap(session.app, "Password sign-in")

  case model.action == Confirming(target:) {
    True ->
      confirmation.view(
        question: "End?",
        consequence: name <> " will have to sign in again.",
        accept: "End session",
        on_cancel: UserCancelledEnd(target),
        on_accept: UserConfirmedEnd(target),
      )

    False ->
      layout.item(
        name: Some(name),
        state: state(session),
        facts: facts(session, model.now, model.local_offset),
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
            False ->
              html.button(
                [
                  attribute.id(end_button_id(target)),
                  attribute.class("action"),
                  attribute.disabled(model.action == Working),
                  event.on_click(UserClickedEnd(target)),
                ],
                [html.text("End")],
              )
          },
        ],
      )
  }
}
