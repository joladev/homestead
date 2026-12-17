import at/did.{type Did}
import at/handle.{type Handle}
import gleam/dynamic/decode.{type Decoder}
import gleam/http
import gleam/http/request.{type Request, Request}
import gleam/int
import gleam/javascript/promise.{type Promise}
import gleam/json.{type Json}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import gleam/time/timestamp.{type Timestamp}
import gleam/uri.{type Uri, Uri}
import homestead/browser.{type File}
import homestead/date
import homestead/json_text
import homestead/session.{type Session}
import lustre/effect.{type Effect}
import rsvp

pub type Software {
  Tranquil(version: String)
  OtherSoftware
}

pub fn server_address(text: String) -> Result(Request(String), Nil) {
  let text = string.trim(text)
  let address = case string.contains(text, "://") {
    True -> text
    False -> "https://" <> text
  }

  case uri.parse(address) {
    Ok(Uri(scheme: Some(_), host: Some(host), ..) as server) if host != "" ->
      request.from_uri(Uri(..server, path: "", query: None, fragment: None))
    Ok(_) | Error(Nil) -> Error(Nil)
  }
}

pub const repository = "did:plc:jj6ajj6duxnlthwtnob4qyuv"

pub const releases = "https://tangled.org/tranquil.farm/tranquil-pds/tags"

pub fn server_name(server: Request(String)) -> String {
  case server.port {
    Some(port) -> server.host <> ":" <> int.to_string(port)
    None -> server.host
  }
}

pub fn health_request(server: Request(String)) -> Request(String) {
  request.set_path(server, "/xrpc/_health")
}

pub fn health_decoder() -> Decoder(Software) {
  use version <- decode.field("version", decode.string)

  case version {
    "tranquil " <> version -> decode.success(Tranquil(version:))
    _ -> decode.success(OtherSoftware)
  }
}

pub type Problem {
  Problem(service: String, reason: Reason)
}

pub type Reason {
  Unreachable
  Refused(error: String, message: String)
  NotUnderstood
}

fn from_server(reason: Reason) -> Problem {
  Problem(service: "the server", reason:)
}

pub fn error_to_problem(
  error: rsvp.Error(body),
  from service: String,
) -> Problem {
  Problem(service:, reason: case error {
    rsvp.NetworkError | rsvp.BadUrl(_) -> Unreachable
    rsvp.HttpError(response) ->
      Refused(error: int.to_string(response.status), message: "")
    rsvp.BadBody | rsvp.JsonError(_) | rsvp.UnhandledResponse(_) ->
      NotUnderstood
  })
}

type Failure {
  Expired
  Failed(problem: Problem)
}

pub fn describe_failed_load(problem: Problem) -> String {
  case problem.reason {
    Unreachable -> "Couldn't reach " <> problem.service
    Refused("RateLimitExceeded", _) -> "Too many requests. Try again later"
    Refused(error:, message: "") ->
      at_sentence_start(problem.service) <> " refused: " <> error
    Refused(message:, ..) -> message
    NotUnderstood -> "Couldn't read " <> problem.service <> "'s answer"
  }
}

pub fn describe(problem: Problem) -> String {
  case problem.reason {
    Refused("RateLimitExceeded", _) -> "Too many attempts. Try again later"
    Unreachable -> "Couldn't reach " <> problem.service
    Refused(_, _) | NotUnderstood ->
      at_sentence_start(problem.service) <> " didn't accept that"
  }
}

fn at_sentence_start(service: String) -> String {
  case string.pop_grapheme(service) {
    Ok(#(first, rest)) -> string.uppercase(first) <> rest
    Error(Nil) -> service
  }
}

pub opaque type Query(answer) {
  Query(path: String, decoder: Decoder(answer))
}

pub type Channel {
  Email
  Discord
  Telegram
  Signal
  OtherChannel(name: String)
}

pub fn channel_name(channel: Channel) -> String {
  case channel {
    Email -> "email"
    Discord -> "discord"
    Telegram -> "telegram"
    Signal -> "signal"
    OtherChannel(name:) -> name
  }
}

pub fn channel_label(channel: Channel) -> String {
  string.capitalise(channel_name(channel))
}

fn channel_decoder() -> Decoder(Channel) {
  use name <- decode.map(decode.string)

  case name {
    "email" -> Email
    "discord" -> Discord
    "telegram" -> Telegram
    "signal" -> Signal
    name -> OtherChannel(name:)
  }
}

pub type Account {
  Account(
    handle: Handle,
    email: Option(String),
    email_verified: Bool,
    contact_channel: Channel,
    contact_verified: Bool,
    is_admin: Bool,
    is_active: Bool,
  )
}

pub type Server {
  Server(
    handle_domains: List(String),
    contact_channels: List(Channel),
    discord_bot: Option(String),
    discord_app_id: Option(String),
    telegram_bot: Option(String),
    invite_required: Bool,
    privacy_policy: Option(String),
    terms_of_service: Option(String),
  )
}

pub type Availability {
  Available
  Unavailable(reason: Option(String))
}

pub type SignInWay {
  WithPassword
  WithoutPassword
  Controlled
}

pub type Contact {
  ByEmail(address: String)
  BySignal(username: String)
  ByDiscord(username: String, email: String)
  ByTelegram(username: String, email: String)
}

pub type NewAccount {
  NewAccount(
    handle: Handle,
    password: String,
    invite_code: Option(String),
    contact: Contact,
  )
}

pub type CreatedAccount {
  CreatedAccount(account: Did, handle: Handle, token: String)
}

pub type SignInStep {
  SignedIn(continue: Uri)
  NeedsApproval
  NeedsAuthenticatorCode
  NeedsSentCode(channel: Channel)
  NeedsServerPage
  NeedsVerification(channel: Channel)
}

pub type MessageStatus {
  Pending
  Processing
  Sent
  FailedToSend
  OtherStatus(name: String)
}

pub fn status_name(status: MessageStatus) -> String {
  case status {
    Pending -> "pending"
    Processing -> "processing"
    Sent -> "sent"
    FailedToSend -> "failed"
    OtherStatus(name:) -> string.lowercase(name)
  }
}

fn status_decoder() -> Decoder(MessageStatus) {
  use name <- decode.map(decode.string)

  case name {
    "Pending" -> Pending
    "Processing" -> Processing
    "Sent" -> Sent
    "Failed" -> FailedToSend
    name -> OtherStatus(name:)
  }
}

pub type SignInAgainMethod {
  Password
  AuthenticatorCode
}

pub type SentMessage {
  SentMessage(
    sent: Timestamp,
    channel: Channel,
    kind: String,
    status: MessageStatus,
    subject: Option(String),
    body: String,
  )
}

pub type ContactPreferences {
  ContactPreferences(preferred: Channel, usernames: List(ChannelUsername))
}

pub type ChannelUsername {
  ChannelUsername(channel: Channel, username: String, verified: Bool)
}

pub type Passkey {
  Passkey(
    id: String,
    name: Option(String),
    created: Timestamp,
    last_used: Option(Timestamp),
  )
}

pub type LinkedAccount {
  LinkedAccount(
    id: String,
    provider: String,
    username: Option(String),
    email: Option(String),
    linked: Timestamp,
  )
}

pub type OlderApps {
  OlderApps(allowed: Bool, has_second_step: Bool)
}

pub type RememberedDevice {
  RememberedDevice(
    id: String,
    name: Option(String),
    user_agent: Option(String),
    remembered_until: Timestamp,
    last_seen: Timestamp,
  )
}

pub type RepoRecord {
  RepoRecord(
    key: String,
    address: String,
    content_id: String,
    json: String,
    preview: String,
  )
}

pub type RecordPage {
  RecordPage(records: List(RepoRecord), next: Option(String))
}

pub type Controller {
  Controller(
    did: Did,
    handle: Option(Handle),
    access: String,
    since: Timestamp,
    is_active: Bool,
    is_local: Bool,
  )
}

pub type ControlledAccount {
  ControlledAccount(
    did: Did,
    handle: Option(Handle),
    access: String,
    since: Timestamp,
  )
}

pub type AccessLevel {
  AccessLevel(name: String, label: String, scopes: String)
}

pub type FoundController {
  FoundController(
    did: Did,
    handle: Option(Handle),
    server: Option(String),
    is_local: Bool,
  )
}

pub type LogEntry {
  LogEntry(id: String, actor: Did, action: String, at: Timestamp)
}

pub type LogPage {
  LogPage(entries: List(LogEntry), total: Int)
}

pub type ServerTotals {
  ServerTotals(accounts: Int, repositories: Int, records: Int, media_bytes: Int)
}

pub type ListedAccount {
  ListedAccount(
    did: Did,
    handle: Handle,
    email: Option(String),
    since: Timestamp,
    is_verified: Bool,
    is_deactivated: Bool,
    has_invites: Bool,
  )
}

pub type AccountPage {
  AccountPage(accounts: List(ListedAccount), next: Option(String))
}

pub type AccountState {
  Running
  Deactivated
  TakenDown
  OtherState(name: String)
}

pub type HostedAccount {
  HostedAccount(did: Did, state: AccountState)
}

pub type HostedPage {
  HostedPage(accounts: List(HostedAccount), next: Option(String))
}

pub type AccountDetails {
  AccountDetails(invited_by: Option(Did))
}

pub type InviteCode {
  InviteCode(
    code: String,
    available: Int,
    is_disabled: Bool,
    created: Timestamp,
    used_by: List(String),
  )
}

pub type ServerPage {
  ServerPage(
    name: String,
    primary: String,
    primary_dark: String,
    secondary: String,
    secondary_dark: String,
    logo: Option(String),
  )
}

pub type MediaPage {
  MediaPage(media: List(String), next: Option(String))
}

pub type AuthenticatorSetup {
  AuthenticatorSetup(secret: String, qr_image: String)
}

pub type Authenticator {
  Authenticator(enabled: Bool, backup_codes_remaining: Int)
}

pub type ActiveSession {
  ActiveSession(
    id: String,
    app: Option(String),
    created: Timestamp,
    expires: Timestamp,
    is_current: Bool,
    scopes: Option(List(String)),
  )
}

pub type ConnectedApp {
  ConnectedApp(
    client_id: String,
    name: String,
    remembered: List(String),
    sessions: List(ActiveSession),
  )
}

pub type AppPassword {
  AppPassword(name: String, created: Timestamp, scopes: Option(String))
}

pub opaque type Command(answer) {
  Command(
    path: String,
    body: String,
    read: fn(String) -> Result(answer, Problem),
  )
}

pub fn account() -> Query(Account) {
  query("com.atproto.server.getSession", [], {
    use handle <- decode.field("handle", handle.decoder())
    use email <- decode.optional_field(
      "email",
      None,
      decode.optional(decode.string),
    )
    use email_verified <- decode.optional_field(
      "emailConfirmed",
      False,
      decode.bool,
    )
    use contact_channel <- decode.field("preferredChannel", channel_decoder())
    use contact_verified <- decode.field(
      "preferredChannelVerified",
      decode.bool,
    )
    use is_admin <- decode.field("isAdmin", decode.bool)
    use is_active <- decode.field("active", decode.bool)

    decode.success(Account(
      handle:,
      email:,
      email_verified:,
      contact_channel:,
      contact_verified:,
      is_admin:,
      is_active:,
    ))
  })
}

pub fn server() -> Query(Server) {
  query("com.atproto.server.describeServer", [], {
    use handle_domains <- decode.optional_field(
      "availableUserDomains",
      [],
      decode.list(decode.string),
    )
    use contact_channels <- decode.optional_field(
      "availableCommsChannels",
      [Email],
      decode.list(channel_decoder()),
    )
    use discord_bot <- optional_text("discordBotUsername")
    use discord_app_id <- optional_text("discordAppId")
    use telegram_bot <- optional_text("telegramBotUsername")
    use invite_required <- decode.optional_field(
      "inviteCodeRequired",
      False,
      decode.bool,
    )
    use privacy_policy <- optional_link("privacyPolicy")
    use terms_of_service <- optional_link("termsOfService")

    decode.success(Server(
      handle_domains:,
      contact_channels:,
      discord_bot:,
      discord_app_id:,
      telegram_bot:,
      invite_required:,
      privacy_policy:,
      terms_of_service:,
    ))
  })
}

fn optional_link(
  name: String,
  next: fn(Option(String)) -> Decoder(answer),
) -> Decoder(answer) {
  decode.optional_field(
    "links",
    None,
    optional_text(name, decode.success),
    next,
  )
}

pub fn handle_availability(
  name: String,
  domain: String,
) -> Query(Availability) {
  Query(
    path: "/oauth/sso/check-handle-available?"
      <> uri.query_to_string([#("handle", name), #("domain", domain)]),
    decoder: {
      use available <- decode.field("available", decode.bool)
      use reason <- optional_text("reason")

      decode.success(case available {
        True -> Available
        False -> Unavailable(reason:)
      })
    },
  )
}

pub fn sign_in_way(account: Did) -> Query(SignInWay) {
  Query(
    path: "/oauth/security-status?"
      <> uri.query_to_string([#("identifier", did.to_string(account))]),
    decoder: {
      use has_password <- decode.field("hasPassword", decode.bool)
      use is_controlled <- decode.field("isDelegated", decode.bool)

      decode.success(case is_controlled, has_password {
        True, _ -> Controlled
        False, True -> WithPassword
        False, False -> WithoutPassword
      })
    },
  )
}

pub fn language() -> Query(Option(String)) {
  query(
    "com.atproto.server.getSession",
    [],
    optional_text("preferredLocale", decode.success),
  )
}

pub fn login_alerts() -> Query(Bool) {
  query(
    "_account.getNotificationPrefs",
    [],
    decode.at(["legacyLoginAlerts"], decode.bool),
  )
}

pub fn sent_messages() -> Query(List(SentMessage)) {
  query(
    "_account.getNotificationHistory",
    [],
    decode.at(
      ["notifications"],
      decode.list({
        use sent <- decode.field("createdAt", date.decoder())
        use channel <- decode.field("channel", channel_decoder())
        use kind <- decode.field("commsType", decode.string)
        use status <- decode.field("status", status_decoder())
        use subject <- optional_text("subject")
        use body <- decode.field("body", decode.string)

        decode.success(SentMessage(
          sent:,
          channel:,
          kind:,
          status:,
          subject:,
          body:,
        ))
      }),
    ),
  )
}

pub fn contact_preferences() -> Query(ContactPreferences) {
  let username = fn(channel: Channel, next) {
    use username <- decode.optional_field(
      channel_name(channel) <> "Username",
      None,
      decode.optional(decode.string),
    )
    use verified <- decode.optional_field(
      channel_name(channel) <> "Verified",
      False,
      decode.bool,
    )

    next(ChannelUsername(
      channel:,
      username: option.unwrap(username, ""),
      verified:,
    ))
  }

  query("_account.getNotificationPrefs", [], {
    use preferred <- decode.field("preferredChannel", channel_decoder())
    use discord <- username(Discord)
    use telegram <- username(Telegram)
    use signal <- username(Signal)

    decode.success(
      ContactPreferences(preferred:, usernames: [discord, telegram, signal]),
    )
  })
}

pub type ProfileRecord {
  ProfileRecord(
    name: Option(String),
    description: Option(String),
    avatar: Option(String),
    banner: Option(String),
  )
}

pub fn profile_record(account: Did) -> Query(ProfileRecord) {
  query(
    "com.atproto.repo.getRecord",
    [
      #("repo", did.to_string(account)),
      #("collection", "app.bsky.actor.profile"),
      #("rkey", "self"),
    ],
    {
      use name <- decode.then(record_text("displayName"))
      use description <- decode.then(record_text("description"))
      use avatar <- decode.then(record_image("avatar"))
      use banner <- decode.then(record_image("banner"))

      decode.success(ProfileRecord(name:, description:, avatar:, banner:))
    },
  )
}

fn record_text(field: String) -> Decoder(Option(String)) {
  use value <- decode.map(decode.optionally_at(
    ["value", field],
    "",
    decode.string,
  ))

  case value {
    "" -> None
    value -> Some(value)
  }
}

fn record_image(field: String) -> Decoder(Option(String)) {
  decode.one_of(
    decode.at(["value", field, "ref", "$link"], decode.string)
      |> decode.map(Some),
    [
      decode.at(["value", field, "cid"], decode.string) |> decode.map(Some),
      decode.success(None),
    ],
  )
}

pub fn display_name(account: Did) -> Query(Option(String)) {
  let account = did.to_string(account)

  query(
    "com.atproto.repo.getRecord",
    [
      #("repo", account),
      #("collection", "app.bsky.actor.profile"),
      #("rkey", "self"),
    ],
    {
      use name <- decode.then(decode.optionally_at(
        ["value", "displayName"],
        "",
        decode.string,
      ))

      case string.trim(name) {
        "" -> decode.success(None)
        name -> decode.success(Some(name))
      }
    },
  )
}

pub fn server_totals() -> Query(ServerTotals) {
  query("_admin.getServerStats", [], {
    use accounts <- decode.field("userCount", decode.int)
    use repositories <- decode.field("repoCount", decode.int)
    use records <- decode.field("recordCount", decode.int)
    use media_bytes <- decode.field("blobStorageBytes", decode.int)

    decode.success(ServerTotals(
      accounts:,
      repositories:,
      records:,
      media_bytes:,
    ))
  })
}

pub fn accounts(after: Option(String)) -> Query(AccountPage) {
  query(
    "com.atproto.admin.searchAccounts",
    case after {
      Some(cursor) -> [#("limit", "100"), #("cursor", cursor)]
      None -> [#("limit", "100")]
    },
    {
      use accounts <- decode.field(
        "accounts",
        decode.list({
          use did <- decode.field("did", did.decoder())
          use handle <- decode.field("handle", handle.decoder())
          use email <- optional_text("email")
          use since <- decode.field("indexedAt", date.decoder())
          use verified <- optional_text("emailConfirmedAt")
          use deactivated <- optional_text("deactivatedAt")
          use invites_disabled <- decode.optional_field(
            "invitesDisabled",
            False,
            decode.bool,
          )

          decode.success(ListedAccount(
            did:,
            handle:,
            email:,
            since:,
            is_verified: option.is_some(verified),
            is_deactivated: option.is_some(deactivated),
            has_invites: !invites_disabled,
          ))
        }),
      )
      use next <- optional_text("cursor")

      decode.success(AccountPage(accounts:, next:))
    },
  )
}

pub fn hosted_accounts(after: Option(String)) -> Query(HostedPage) {
  query(
    "com.atproto.sync.listRepos",
    case after {
      Some(cursor) -> [#("limit", "1000"), #("cursor", cursor)]
      None -> [#("limit", "1000")]
    },
    {
      use accounts <- decode.field(
        "repos",
        decode.list({
          use did <- decode.field("did", did.decoder())
          use is_active <- decode.field("active", decode.bool)
          use status <- optional_text("status")

          decode.success(
            HostedAccount(did:, state: case is_active, status {
              True, _ -> Running
              False, Some("takendown") -> TakenDown
              False, Some("deactivated") -> Deactivated
              False, Some(name) -> OtherState(name:)
              False, None -> OtherState(name: "inactive")
            }),
          )
        }),
      )
      use next <- optional_text("cursor")

      decode.success(HostedPage(accounts:, next:))
    },
  )
}

pub fn account_details(account: Did) -> Query(AccountDetails) {
  query(
    "com.atproto.admin.getAccountInfo",
    [#("did", did.to_string(account))],
    {
      use invited_by <- decode.optional_field(
        "invitedBy",
        None,
        decode.optional_field(
          "createdBy",
          None,
          decode.optional(did.decoder()),
          decode.success,
        ),
      )

      decode.success(AccountDetails(invited_by:))
    },
  )
}

pub fn software() -> Query(Software) {
  query("_health", [], health_decoder())
}

pub fn invite_codes_required() -> Query(Bool) {
  query(
    "com.atproto.server.describeServer",
    [],
    decode.optional_field(
      "inviteCodeRequired",
      False,
      decode.bool,
      decode.success,
    ),
  )
}

pub fn invite_codes() -> Query(List(InviteCode)) {
  query(
    "com.atproto.server.getAccountInviteCodes",
    [],
    decode.at(
      ["codes"],
      decode.list({
        use code <- decode.field("code", decode.string)
        use available <- decode.field("available", decode.int)
        use is_disabled <- decode.field("disabled", decode.bool)
        use created <- decode.field("createdAt", date.decoder())
        use used_by <- decode.field(
          "uses",
          decode.list({
            use did <- decode.field("usedBy", decode.string)
            use handle <- optional_text("usedByHandle")

            decode.success(option.unwrap(handle, did))
          }),
        )

        decode.success(InviteCode(
          code:,
          available:,
          is_disabled:,
          created:,
          used_by:,
        ))
      }),
    ),
  )
}

pub fn server_page() -> Query(ServerPage) {
  let colour = fn(name: String, next) {
    use colour <- optional_text(name)

    next(option.unwrap(colour, ""))
  }

  query("_server.getConfig", [], {
    use name <- decode.field("serverName", decode.string)
    use primary <- colour("primaryColor")
    use primary_dark <- colour("primaryColorDark")
    use secondary <- colour("secondaryColor")
    use secondary_dark <- colour("secondaryColorDark")
    use logo <- optional_text("logoCid")

    decode.success(ServerPage(
      name:,
      primary:,
      primary_dark:,
      secondary:,
      secondary_dark:,
      logo:,
    ))
  })
}

pub fn signal_linked() -> Query(Bool) {
  query("_admin.getSignalStatus", [], decode.at(["linked"], decode.bool))
}

pub fn media(account: Did, after: Option(String)) -> Query(MediaPage) {
  let account = did.to_string(account)

  let page = [#("did", account), #("limit", "1000")]

  query(
    "com.atproto.sync.listBlobs",
    case after {
      Some(cursor) -> list.append(page, [#("cursor", cursor)])
      None -> page
    },
    {
      use media <- decode.field("cids", decode.list(decode.string))
      use next <- optional_text("cursor")

      decode.success(MediaPage(media:, next:))
    },
  )
}

pub fn controllers() -> Query(List(Controller)) {
  query(
    "_delegation.listControllers",
    [],
    decode.at(
      ["controllers"],
      decode.list({
        use did <- decode.field("did", did.decoder())
        use handle <- optional_handle()
        use access <- decode.field("grantedScopes", decode.string)
        use since <- decode.field("grantedAt", date.decoder())
        use is_active <- decode.field("isActive", decode.bool)
        use is_local <- decode.field("isLocal", decode.bool)

        decode.success(Controller(
          did:,
          handle:,
          access:,
          since:,
          is_active:,
          is_local:,
        ))
      }),
    ),
  )
}

pub fn controlled_accounts() -> Query(List(ControlledAccount)) {
  query(
    "_delegation.listControlledAccounts",
    [],
    decode.at(
      ["accounts"],
      decode.list({
        use did <- decode.field("did", did.decoder())
        use handle <- optional_handle()
        use access <- decode.field("grantedScopes", decode.string)
        use since <- decode.field("grantedAt", date.decoder())

        decode.success(ControlledAccount(did:, handle:, access:, since:))
      }),
    ),
  )
}

pub fn access_levels() -> Query(List(AccessLevel)) {
  query(
    "_delegation.getScopePresets",
    [],
    decode.at(
      ["presets"],
      decode.list({
        use name <- decode.field("name", decode.string)
        use label <- decode.field("label", decode.string)
        use scopes <- decode.field("scopes", decode.string)

        decode.success(AccessLevel(name:, label:, scopes:))
      }),
    ),
  )
}

pub fn find_controller(identifier: String) -> Query(FoundController) {
  query("_delegation.resolveController", [#("identifier", identifier)], {
    use did <- decode.field("did", did.decoder())
    use handle <- optional_handle()
    use server <- optional_text("pdsUrl")
    use is_local <- decode.field("isLocal", decode.bool)

    decode.success(FoundController(did:, handle:, server:, is_local:))
  })
}

pub fn delegation_log(offset: Int) -> Query(LogPage) {
  query(
    "_delegation.getAuditLog",
    [#("limit", "20"), #("offset", int.to_string(offset))],
    {
      use entries <- decode.field(
        "entries",
        decode.list({
          use id <- decode.field("id", decode.string)
          use actor <- decode.field("actorDid", did.decoder())
          use action <- decode.field("actionType", decode.string)
          use at <- decode.field("createdAt", date.decoder())

          decode.success(LogEntry(id:, actor:, action:, at:))
        }),
      )
      use total <- decode.field("total", decode.int)

      decode.success(LogPage(entries:, total:))
    },
  )
}

pub fn collections(account: Did) -> Query(List(String)) {
  let account = did.to_string(account)

  query(
    "com.atproto.repo.describeRepo",
    [#("repo", account)],
    decode.at(["collections"], decode.list(decode.string)),
  )
}

const records_per_page = 50

pub fn records(
  account: Did,
  collection: String,
  after: Option(String),
) -> Query(RecordPage) {
  let account = did.to_string(account)

  let page = [
    #("repo", account),
    #("collection", collection),
    #("limit", int.to_string(records_per_page)),
  ]

  query(
    "com.atproto.repo.listRecords",
    case after {
      Some(cursor) -> list.append(page, [#("cursor", cursor)])
      None -> page
    },
    {
      use records <- decode.field("records", decode.list(record_decoder()))
      use cursor <- optional_text("cursor")

      decode.success(
        RecordPage(
          records:,
          next: case list.length(records) < records_per_page {
            True -> None
            False -> cursor
          },
        ),
      )
    },
  )
}

pub fn record(
  account: Did,
  collection: String,
  key: String,
) -> Query(RepoRecord) {
  let account = did.to_string(account)

  query(
    "com.atproto.repo.getRecord",
    [#("repo", account), #("collection", collection), #("rkey", key)],
    record_decoder(),
  )
}

fn record_decoder() -> Decoder(RepoRecord) {
  use address <- decode.field("uri", decode.string)
  use content_id <- decode.field("cid", decode.string)
  use value <- decode.field("value", decode.dynamic)

  decode.success(RepoRecord(
    key: string.split(address, "/") |> list.last |> result.unwrap(""),
    address:,
    content_id:,
    json: json_text.pretty(value),
    preview: json_text.compact(value),
  ))
}

pub fn passkeys() -> Query(List(Passkey)) {
  query(
    "com.atproto.server.listPasskeys",
    [],
    decode.at(["passkeys"], {
      decode.list({
        use id <- decode.field("id", decode.string)
        use name <- decode.field("friendlyName", decode.optional(decode.string))
        use created <- decode.field("createdAt", date.decoder())
        use last_used <- decode.field(
          "lastUsed",
          decode.optional(date.decoder()),
        )

        decode.success(Passkey(id:, name:, created:, last_used:))
      })
    }),
  )
}

pub fn authenticator() -> Query(Authenticator) {
  query("com.atproto.server.getTotpStatus", [], {
    use enabled <- decode.field("enabled", decode.bool)
    use backup_codes_remaining <- decode.field(
      "backupCodesRemaining",
      decode.int,
    )

    decode.success(Authenticator(enabled:, backup_codes_remaining:))
  })
}

pub fn has_password() -> Query(Bool) {
  query(
    "_account.getPasswordStatus",
    [],
    decode.at(["hasPassword"], decode.bool),
  )
}

pub fn linked_account_providers() -> Query(List(String)) {
  Query(
    path: "/oauth/sso/providers",
    decoder: decode.at(
      ["providers"],
      decode.list(decode.at(["name"], decode.string)),
    ),
  )
}

pub fn linked_accounts() -> Query(List(LinkedAccount)) {
  Query(
    path: "/oauth/sso/linked",
    decoder: decode.at(
      ["accounts"],
      decode.list({
        use id <- decode.field("id", decode.string)
        use provider <- decode.field("provider_name", decode.string)
        use username <- optional_text("provider_username")
        use email <- optional_text("provider_email")
        use linked <- decode.field("created_at", date.decoder())

        decode.success(LinkedAccount(id:, provider:, username:, email:, linked:))
      }),
    ),
  )
}

pub fn older_apps() -> Query(OlderApps) {
  query("_account.getLegacyLoginPreference", [], {
    use allowed <- decode.field("allowLegacyLogin", decode.bool)
    use has_second_step <- decode.field("hasMfa", decode.bool)

    decode.success(OlderApps(allowed:, has_second_step:))
  })
}

pub fn remembered_devices() -> Query(List(RememberedDevice)) {
  query(
    "_account.listTrustedDevices",
    [],
    decode.at(
      ["devices"],
      decode.list({
        use id <- decode.field("id", decode.string)
        use name <- optional_text("friendlyName")
        use user_agent <- optional_text("userAgent")
        use remembered_until <- decode.field("trustedUntil", date.decoder())
        use last_seen <- decode.field("lastSeenAt", date.decoder())

        decode.success(RememberedDevice(
          id:,
          name:,
          user_agent:,
          remembered_until:,
          last_seen:,
        ))
      }),
    ),
  )
}

pub fn sign_in_again_methods() -> Query(List(SignInAgainMethod)) {
  let methods = {
    use names <- decode.map(decode.list(decode.string))

    list.filter_map(names, fn(name) {
      case name {
        "password" -> Ok(Password)
        "totp" -> Ok(AuthenticatorCode)
        _ -> Error(Nil)
      }
    })
  }

  query(
    "_account.getReauthStatus",
    [],
    decode.at(["availableMethods"], methods),
  )
}

pub fn sessions() -> Query(List(ActiveSession)) {
  query(
    "_account.listSessions",
    [],
    decode.at(["sessions"], decode.list(session_decoder())),
  )
}

pub fn connected_apps() -> Query(List(ConnectedApp)) {
  query(
    "_account.listConnectedApps",
    [],
    decode.at(["apps"], {
      decode.list({
        use client_id <- decode.field("clientId", decode.string)
        use name <- decode.field("clientName", decode.string)
        use remembered <- decode.field(
          "rememberedScopes",
          decode.list(decode.string),
        )
        use sessions <- decode.field("sessions", decode.list(session_decoder()))

        decode.success(ConnectedApp(client_id:, name:, remembered:, sessions:))
      })
    }),
  )
}

fn session_decoder() -> Decoder(ActiveSession) {
  use id <- decode.field("id", decode.string)
  use app <- decode.field("clientName", decode.optional(decode.string))
  use created <- decode.field("createdAt", date.decoder())
  use expires <- decode.field("expiresAt", date.decoder())
  use is_current <- decode.field("isCurrent", decode.bool)
  use scopes <- decode.optional_field(
    "scopes",
    None,
    decode.optional(decode.list(decode.string)),
  )

  decode.success(ActiveSession(
    id:,
    app:,
    created:,
    expires:,
    is_current:,
    scopes:,
  ))
}

pub fn app_passwords() -> Query(List(AppPassword)) {
  query(
    "com.atproto.server.listAppPasswords",
    [],
    decode.at(["passwords"], {
      decode.list({
        use name <- decode.field("name", decode.string)
        use created <- decode.field("createdAt", date.decoder())
        use scopes <- decode.optional_field(
          "scopes",
          None,
          decode.optional(decode.string),
        )

        decode.success(AppPassword(name:, created:, scopes:))
      })
    }),
  )
}

pub fn create_app_password(
  name: String,
  scopes: Option(String),
) -> Command(String) {
  let body = case scopes {
    Some(scopes) -> [
      #("name", json.string(name)),
      #("scopes", json.string(scopes)),
    ]
    None -> [#("name", json.string(name))]
  }

  command_returning(
    "com.atproto.server.createAppPassword",
    json.object(body),
    decode.at(["password"], decode.string),
  )
}

pub fn save_record(
  account: Did,
  collection: String,
  key: String,
  record: String,
) -> Command(Nil) {
  let account = did.to_string(account)

  Command(
    path: "/xrpc/com.atproto.repo.putRecord",
    body: record_body(
      [
        #("repo", json.string(account)),
        #("collection", json.string(collection)),
        #("rkey", json.string(key)),
      ],
      record,
    ),
    read: fn(_) { Ok(Nil) },
  )
}

pub fn create_record(
  account: Did,
  collection: String,
  key: Option(String),
  record: String,
) -> Command(String) {
  let account = did.to_string(account)

  let place = [
    #("repo", json.string(account)),
    #("collection", json.string(collection)),
  ]

  Command(
    path: "/xrpc/com.atproto.repo.createRecord",
    body: record_body(
      case key {
        Some(key) -> list.append(place, [#("rkey", json.string(key))])
        None -> place
      },
      record,
    ),
    read: fn(answer) {
      json.parse(answer, decode.at(["uri"], decode.string))
      |> result.replace_error(from_server(NotUnderstood))
      |> result.try(fn(address) {
        string.split(address, "/")
        |> list.last
        |> result.replace_error(from_server(NotUnderstood))
      })
    },
  )
}

pub fn delete_record(
  account: Did,
  collection: String,
  key: String,
) -> Command(Nil) {
  let account = did.to_string(account)

  command(
    "com.atproto.repo.deleteRecord",
    json.object([
      #("repo", json.string(account)),
      #("collection", json.string(collection)),
      #("rkey", json.string(key)),
    ]),
  )
}

fn record_body(place: List(#(String, Json)), record: String) -> String {
  string.drop_end(json.to_string(json.object(place)), 1)
  <> ",\"record\":"
  <> record
  <> "}"
}

pub fn set_account_invites(account: Did, enabled: Bool) -> Command(Nil) {
  command(
    case enabled {
      True -> "com.atproto.admin.enableAccountInvites"
      False -> "com.atproto.admin.disableAccountInvites"
    },
    json.object([#("account", did.to_json(account))]),
  )
}

pub fn take_down(account: Did) -> Command(Nil) {
  set_takedown(account, True)
}

pub fn restore(account: Did) -> Command(Nil) {
  set_takedown(account, False)
}

fn set_takedown(account: Did, is_applied: Bool) -> Command(Nil) {
  command(
    "com.atproto.admin.updateSubjectStatus",
    json.object([
      #(
        "subject",
        json.object([
          #("$type", json.string("com.atproto.admin.defs#repoRef")),
          #("did", did.to_json(account)),
        ]),
      ),
      #("takedown", json.object([#("applied", json.bool(is_applied))])),
    ]),
  )
}

pub fn reset_account_password(account: Did, password: String) -> Command(Nil) {
  command(
    "com.atproto.admin.updateAccountPassword",
    json.object([
      #("did", did.to_json(account)),
      #("password", json.string(password)),
    ]),
  )
}

pub fn change_account_handle(account: Did, handle: Handle) -> Command(Nil) {
  command(
    "com.atproto.admin.updateAccountHandle",
    json.object([
      #("did", did.to_json(account)),
      #("handle", handle.to_json(handle)),
    ]),
  )
}

pub fn change_account_email(account: Did, email: String) -> Command(Nil) {
  command(
    "com.atproto.admin.updateAccountEmail",
    json.object([
      #("account", did.to_json(account)),
      #("email", json.string(email)),
    ]),
  )
}

pub fn send_email(
  to recipient: Did,
  from sender: Did,
  subject subject: String,
  text text: String,
) -> Command(Nil) {
  command(
    "com.atproto.admin.sendEmail",
    json.object([
      #("recipientDid", did.to_json(recipient)),
      #("senderDid", did.to_json(sender)),
      #("subject", json.string(subject)),
      #("content", json.string(text)),
    ]),
  )
}

pub fn make_admin(account: Did) -> Command(Nil) {
  set_admin(account, True)
}

pub fn remove_admin(account: Did) -> Command(Nil) {
  set_admin(account, False)
}

fn set_admin(account: Did, is_admin: Bool) -> Command(Nil) {
  command(
    "_admin.setAdminStatus",
    json.object([
      #("did", did.to_json(account)),
      #("admin", json.bool(is_admin)),
    ]),
  )
}

pub fn delete_account_as_admin(account: Did) -> Command(Nil) {
  command(
    "com.atproto.admin.deleteAccount",
    json.object([#("did", did.to_json(account))]),
  )
}

pub fn create_invite_code(uses: Int) -> Command(String) {
  command_returning(
    "com.atproto.server.createInviteCode",
    json.object([#("useCount", json.int(uses))]),
    decode.at(["code"], decode.string),
  )
}

pub fn disable_invite_code(code: String) -> Command(Nil) {
  command(
    "com.atproto.admin.disableInviteCodes",
    json.object([#("codes", json.array([code], json.string))]),
  )
}

pub fn save_server_page(page: ServerPage) -> Command(Nil) {
  command(
    "_admin.updateServerConfig",
    json.object([
      #("serverName", json.string(page.name)),
      #("primaryColor", json.string(page.primary)),
      #("primaryColorDark", json.string(page.primary_dark)),
      #("secondaryColor", json.string(page.secondary)),
      #("secondaryColorDark", json.string(page.secondary_dark)),
      #("logoCid", json.string(option.unwrap(page.logo, ""))),
    ]),
  )
}

pub fn link_signal() -> Command(String) {
  command_returning(
    "_admin.linkSignalDevice",
    json.object([]),
    decode.at(["qrBase64"], decode.string),
  )
}

pub fn unlink_signal() -> Command(Nil) {
  command("_admin.unlinkSignalDevice", json.object([]))
}

pub fn add_controller(controller: Did, access: String) -> Command(Nil) {
  command(
    "_delegation.addController",
    json.object([
      #("controller_did", did.to_json(controller)),
      #("granted_scopes", json.string(access)),
    ]),
  )
}

pub fn remove_controller(controller: Did) -> Command(Nil) {
  command(
    "_delegation.removeController",
    json.object([#("controller_did", did.to_json(controller))]),
  )
}

pub fn create_controlled_account(
  handle: String,
  email: Option(String),
  access: String,
) -> Command(Nil) {
  let account = [
    #("handle", json.string(handle)),
    #("controllerScopes", json.string(access)),
  ]

  command(
    "_delegation.createDelegatedAccount",
    json.object(case email {
      Some(email) -> [#("email", json.string(email)), ..account]
      None -> account
    }),
  )
}

pub fn delete_controlled_account(account: Did) -> Command(Nil) {
  command(
    "_delegation.deleteControlledAccount",
    json.object([#("did", did.to_json(account))]),
  )
}

pub fn rename_passkey(id: String, name: String) -> Command(Nil) {
  command(
    "com.atproto.server.updatePasskey",
    json.object([
      #("id", json.string(id)),
      #("friendlyName", json.string(name)),
    ]),
  )
}

pub fn delete_passkey(id: String) -> Command(Nil) {
  command(
    "com.atproto.server.deletePasskey",
    json.object([#("id", json.string(id))]),
  )
}

pub fn prepare_authenticator() -> Command(AuthenticatorSetup) {
  command_returning("com.atproto.server.createTotpSecret", json.object([]), {
    use secret <- decode.field("secret", decode.string)
    use qr_image <- decode.field("qrBase64", decode.string)

    decode.success(AuthenticatorSetup(secret:, qr_image:))
  })
}

pub fn enable_authenticator(code: String) -> Command(List(String)) {
  command_returning(
    "com.atproto.server.enableTotp",
    json.object([#("code", json.string(code))]),
    backup_codes_decoder(),
  )
}

pub fn disable_authenticator(password: String, code: String) -> Command(Nil) {
  command(
    "com.atproto.server.disableTotp",
    json.object([
      #("password", json.string(password)),
      #("code", json.string(code)),
    ]),
  )
}

pub fn replace_backup_codes(
  password: String,
  code: String,
) -> Command(List(String)) {
  command_returning(
    "com.atproto.server.regenerateBackupCodes",
    json.object([
      #("password", json.string(password)),
      #("code", json.string(code)),
    ]),
    backup_codes_decoder(),
  )
}

pub fn change_password(current: String, new: String) -> Command(Nil) {
  command(
    "_account.changePassword",
    json.object([
      #("currentPassword", json.string(current)),
      #("newPassword", json.string(new)),
    ]),
  )
}

pub fn set_password(new: String) -> Command(Nil) {
  command(
    "_account.setPassword",
    json.object([#("newPassword", json.string(new))]),
  )
}

pub fn remove_password() -> Command(Nil) {
  command("_account.removePassword", json.object([]))
}

pub fn unlink_account(id: String) -> Command(Nil) {
  Command(
    path: "/oauth/sso/unlink",
    body: json.to_string(json.object([#("id", json.string(id))])),
    read: fn(_) { Ok(Nil) },
  )
}

pub fn allow_older_apps(allowed: Bool) -> Command(Nil) {
  command(
    "_account.updateLegacyLoginPreference",
    json.object([#("allowLegacyLogin", json.bool(allowed))]),
  )
}

pub fn rename_device(id: String, name: String) -> Command(Nil) {
  command(
    "_account.updateTrustedDevice",
    json.object([
      #("deviceId", json.string(id)),
      #("friendlyName", json.string(name)),
    ]),
  )
}

pub fn forget_device(id: String) -> Command(Nil) {
  command(
    "_account.revokeTrustedDevice",
    json.object([#("deviceId", json.string(id))]),
  )
}

pub fn sign_in_again_with_password(password: String) -> Command(Nil) {
  command(
    "_account.reauthPassword",
    json.object([#("password", json.string(password))]),
  )
}

pub fn sign_in_again_with_code(code: String) -> Command(Nil) {
  command("_account.reauthTotp", json.object([#("code", json.string(code))]))
}

pub fn revoke_app_password(name: String) -> Command(Nil) {
  command(
    "com.atproto.server.revokeAppPassword",
    json.object([#("name", json.string(name))]),
  )
}

pub fn change_handle(handle: String) -> Command(Nil) {
  command(
    "com.atproto.identity.updateHandle",
    json.object([#("handle", json.string(handle))]),
  )
}

pub fn resend_verification(account: Did) -> Command(Nil) {
  let account = did.to_string(account)

  command(
    "com.atproto.server.resendVerification",
    json.object([#("did", json.string(account))]),
  )
}

pub fn confirm_email(email: String, code: String) -> Command(Nil) {
  command(
    "com.atproto.server.confirmEmail",
    json.object([#("email", json.string(email)), #("token", json.string(code))]),
  )
}

pub fn request_email_change(new_email: String) -> Command(Bool) {
  command_returning(
    "com.atproto.server.requestEmailUpdate",
    json.object([#("newEmail", json.string(new_email))]),
    decode.at(["tokenRequired"], decode.bool),
  )
}

pub fn change_email(email: String, code: Option(String)) -> Command(Nil) {
  command(
    "com.atproto.server.updateEmail",
    json.object(case code {
      Some(code) -> [
        #("email", json.string(email)),
        #("token", json.string(code)),
      ]
      None -> [#("email", json.string(email))]
    }),
  )
}

pub fn update_contact(
  preferred: Channel,
  usernames: List(#(Channel, String)),
) -> Command(Nil) {
  let usernames =
    list.map(usernames, fn(entry) {
      let #(channel, username) = entry

      #(channel_name(channel) <> "Username", json.string(username))
    })

  command(
    "_account.updateNotificationPrefs",
    json.object([
      #("preferredChannel", json.string(channel_name(preferred))),
      ..usernames
    ]),
  )
}

pub fn set_language(code: String) -> Command(Nil) {
  command(
    "_account.updateLocale",
    json.object([#("preferredLocale", json.string(code))]),
  )
}

pub fn request_account_deletion() -> Command(Nil) {
  command("com.atproto.server.requestAccountDelete", json.object([]))
}

pub fn activate_account() -> Command(Nil) {
  command("com.atproto.server.activateAccount", json.object([]))
}

pub fn set_login_alerts(enabled: Bool) -> Command(Nil) {
  command(
    "_account.updateNotificationPrefs",
    json.object([#("legacyLoginAlerts", json.bool(enabled))]),
  )
}

pub fn confirm_channel(
  channel: Channel,
  username: String,
  code: String,
) -> Command(Nil) {
  command(
    "_account.confirmChannelVerification",
    json.object([
      #("channel", json.string(channel_name(channel))),
      #("identifier", json.string(username)),
      #("code", json.string(code)),
    ]),
  )
}

pub fn end_session(id: String) -> Command(Nil) {
  command(
    "_account.revokeSession",
    json.object([#("sessionId", json.string(id))]),
  )
}

pub fn end_other_sessions() -> Command(Nil) {
  command("_account.revokeAllSessions", json.object([]))
}

pub fn forget_app_choices(client_id: String) -> Command(Nil) {
  command(
    "_account.revokeAppChoices",
    json.object([#("clientId", json.string(client_id))]),
  )
}

pub fn create_account(new: NewAccount) -> Command(CreatedAccount) {
  let channel = fn(name) { #("verificationChannel", json.string(name)) }
  let contact = case new.contact {
    ByEmail(address:) -> [channel("email"), #("email", json.string(address))]
    BySignal(username:) -> [
      channel("signal"),
      #("signalUsername", json.string(username)),
    ]
    ByDiscord(username:, email:) -> [
      channel("discord"),
      #("discordUsername", json.string(username)),
      #("email", json.string(email)),
    ]
    ByTelegram(username:, email:) -> [
      channel("telegram"),
      #("telegramUsername", json.string(username)),
      #("email", json.string(email)),
    ]
  }
  let invite_code = case new.invite_code {
    Some(code) -> [#("inviteCode", json.string(code))]
    None -> []
  }

  command_returning(
    "com.atproto.server.createAccount",
    json.object(
      list.flatten([
        [
          #("handle", handle.to_json(new.handle)),
          #("password", json.string(new.password)),
        ],
        invite_code,
        contact,
      ]),
    ),
    {
      use account <- decode.field("did", did.decoder())
      use handle <- decode.field("handle", handle.decoder())
      use token <- decode.field("accessJwt", decode.string)

      decode.success(CreatedAccount(account:, handle:, token:))
    },
  )
}

pub fn confirm_sign_up(account: Did, code: String) -> Command(String) {
  command_returning(
    "com.atproto.server.confirmSignup",
    json.object([
      #("did", did.to_json(account)),
      #("verificationCode", json.string(code)),
    ]),
    decode.at(["accessJwt"], decode.string),
  )
}

pub fn is_verified(account: Did, channel: Channel) -> Command(Bool) {
  command_returning(
    "_checkChannelVerified",
    json.object([
      #("did", did.to_json(account)),
      #("channel", json.string(channel_name(channel))),
    ]),
    decode.at(["verified"], decode.bool),
  )
}

pub fn enter_code(request: String, code: String) -> Command(SignInStep) {
  Command(
    path: "/oauth/authorize/2fa",
    body: json.to_string(
      json.object([
        #("request_uri", json.string(request)),
        #("code", json.string(code)),
        #("trust_device", json.bool(False)),
      ]),
    ),
    read: read_step,
  )
}

pub fn approve(request: String, scopes: List(String)) -> Command(SignInStep) {
  Command(
    path: "/oauth/authorize/consent",
    body: json.to_string(
      json.object([
        #("request_uri", json.string(request)),
        #("approved_scopes", json.array(scopes, json.string)),
        #("remember", json.bool(True)),
      ]),
    ),
    read: read_step,
  )
}

pub fn enter_password(
  server: Request(String),
  request: String,
  account: Did,
  password: String,
  to_message: fn(Result(SignInStep, Problem)) -> message,
) -> Effect(message) {
  let body =
    json.object([
      #("request_uri", json.string(request)),
      #("username", did.to_json(account)),
      #("password", json.string(password)),
      #("remember_device", json.bool(False)),
    ])

  rsvp.send(
    posting(server, "/oauth/authorize", json.to_string(body)),
    rsvp.expect_any_response(fn(response) {
      to_message(case response {
        Ok(response) ->
          case read_step(response.body), response.status {
            Ok(step), _ -> Ok(step)
            Error(problem), 200 -> Error(problem)
            Error(_), _ -> Error(refusal(response.body))
          }
        Error(_) -> Error(from_server(Unreachable))
      })
    }),
  )
}

fn read_step(body: String) -> Result(SignInStep, Problem) {
  json.parse(body, sign_in_step_decoder())
  |> result.replace_error(from_server(NotUnderstood))
}

pub fn sign_in_step_decoder() -> Decoder(SignInStep) {
  let continuing = {
    use address <- decode.field("redirect_uri", decode.string)

    case uri.parse(address) {
      Ok(Uri(host: Some(_), ..) as continue) ->
        decode.success(SignedIn(continue:))
      Ok(Uri(host: None, path: "/app/oauth/consent", ..)) ->
        decode.success(NeedsApproval)
      Ok(_) | Error(Nil) -> decode.failure(NeedsApproval, "SignInStep")
    }
  }
  let authenticator = {
    use _ <- decode.field("needs_totp", decode.bool)

    decode.success(NeedsAuthenticatorCode)
  }
  let sent_code = {
    use _ <- decode.field("needs_2fa", decode.bool)
    use channel <- decode.field("channel", channel_decoder())

    decode.success(NeedsSentCode(channel:))
  }
  let server_page = {
    use _ <- decode.field("next", decode.string)

    decode.success(NeedsServerPage)
  }
  let verification = {
    use error <- decode.field("error", decode.string)
    use channel <- decode.field("channel", channel_decoder())

    case error {
      "account_not_verified" -> decode.success(NeedsVerification(channel:))
      _ -> decode.failure(NeedsVerification(channel:), "SignInStep")
    }
  }

  decode.one_of(continuing, or: [
    authenticator,
    sent_code,
    server_page,
    verification,
  ])
}

pub fn ask(
  server: Request(String),
  query: Query(answer),
  to_message: fn(Result(answer, Problem)) -> message,
) -> Effect(message) {
  rsvp.send(
    addressed(server, query.path),
    answered(parse(query, _), to_message),
  )
}

pub fn submit(
  server: Request(String),
  command: Command(answer),
  to_message: fn(Result(answer, Problem)) -> message,
) -> Effect(message) {
  rsvp.send(
    posting(server, command.path, command.body),
    answered(command.read, to_message),
  )
}

pub fn close_session(
  server: Request(String),
  token: String,
  to_message: fn(Result(Nil, Problem)) -> message,
) -> Effect(message) {
  rsvp.send(
    posting(server, "/xrpc/com.atproto.server.deleteSession", "{}")
      |> request.set_header("authorization", "Bearer " <> token),
    answered(fn(_) { Ok(Nil) }, to_message),
  )
}

fn addressed(server: Request(String), path: String) -> Request(String) {
  let request = case string.split_once(path, "?") {
    Ok(#(path, query)) -> Request(..server, path:, query: Some(query))
    Error(Nil) -> Request(..server, path:, query: None)
  }

  request.set_header(request, "accept", "application/json")
}

fn posting(
  server: Request(String),
  path: String,
  body: String,
) -> Request(String) {
  addressed(server, path)
  |> request.set_method(http.Post)
  |> request.set_header("content-type", "application/json")
  |> request.set_body(body)
}

fn answered(
  read: fn(String) -> Result(answer, Problem),
  to_message: fn(Result(answer, Problem)) -> message,
) -> rsvp.Handler(String, message) {
  rsvp.expect_any_response(fn(response) {
    to_message(case response {
      Ok(response) if response.status == 200 -> read(response.body)
      Ok(response) -> Error(refusal(response.body))
      Error(_) -> Error(from_server(Unreachable))
    })
  })
}

pub fn parse(query: Query(answer), body: String) -> Result(answer, Problem) {
  json.parse(body, query.decoder)
  |> result.replace_error(from_server(NotUnderstood))
}

fn fetch(
  session: Session,
  query: Query(answer),
) -> Promise(Result(answer, Failure)) {
  use response <- promise.map(session.get(session, query.path))
  use body <- result.try(accepted(response))

  parse(query, body) |> result.map_error(Failed)
}

fn run(
  session: Session,
  command: Command(answer),
) -> Promise(Result(answer, Failure)) {
  let body = command.body
  use response <- promise.map(session.post(session, command.path, body))
  use answer <- result.try(accepted(response))

  command.read(answer) |> result.map_error(Failed)
}

fn report(
  session: Session,
  start: fn() -> Promise(Result(answer, Failure)),
  to_message: fn(Result(answer, Problem)) -> message,
) -> Effect(message) {
  use dispatch <- effect.from

  start()
  |> promise.tap(fn(outcome) {
    case outcome {
      Ok(answer) -> dispatch(to_message(Ok(answer)))
      Error(Failed(problem:)) -> dispatch(to_message(Error(problem)))
      Error(Expired) -> session.expire(session)
    }
  })

  Nil
}

pub fn load(
  session: Session,
  query: Query(answer),
  to_message: fn(Result(answer, Problem)) -> message,
) -> Effect(message) {
  report(session, fn() { fetch(session, query) }, to_message)
}

pub fn perform(
  session: Session,
  command: Command(answer),
  to_message: fn(Result(answer, Problem)) -> message,
) -> Effect(message) {
  report(session, fn() { run(session, command) }, to_message)
}

pub fn upload_media(
  session: Session,
  file: File,
  to_message: fn(Result(String, Problem)) -> message,
) -> Effect(message) {
  report(
    session,
    fn() {
      use response <- promise.map(session.upload(
        session,
        "/xrpc/com.atproto.repo.uploadBlob",
        file,
      ))
      use answer <- result.try(accepted(response))

      json.parse(answer, decode.at(["blob", "ref", "$link"], decode.string))
      |> result.replace_error(Failed(from_server(NotUnderstood)))
    },
    to_message,
  )
}

pub fn save_repository(
  session: Session,
  filename: String,
  to_message: fn(Result(Nil, Problem)) -> message,
) -> Effect(message) {
  let path =
    "/xrpc/com.atproto.sync.getRepo?"
    <> uri.query_to_string([
      #("did", did.to_string(session.account(session))),
    ])

  report(
    session,
    fn() {
      use response <- promise.map(session.save(session, path, filename))

      accepted(response) |> result.replace(Nil)
    },
    to_message,
  )
}

pub fn delete_account(
  session: Session,
  password: String,
  code: String,
  to_message: fn(Result(Nil, Problem)) -> message,
) -> Effect(message) {
  rsvp.post(
    session.origin(session) <> "/xrpc/com.atproto.server.deleteAccount",
    json.object([
      #("did", json.string(did.to_string(session.account(session)))),
      #("password", json.string(password)),
      #("token", json.string(code)),
    ]),
    rsvp.expect_any_response(fn(response) {
      to_message(case response {
        Ok(response) if response.status == 200 -> {
          session.forget(session)

          Ok(Nil)
        }
        Ok(response) -> Error(refusal(response.body))
        Error(_) -> Error(from_server(Unreachable))
      })
    }),
  )
}

fn refusal(body: String) -> Problem {
  let decoder = {
    use error <- decode.field("error", decode.string)
    use message <- decode.optional_field("message", "", decode.string)
    use message <- decode.optional_field(
      "error_description",
      message,
      decode.string,
    )

    decode.success(Refused(error:, message:))
  }

  from_server(case json.parse(body, decoder) {
    Ok(refused) -> refused
    Error(_) -> NotUnderstood
  })
}

fn accepted(
  response: Result(#(Int, String), session.Problem),
) -> Result(String, Failure) {
  case response {
    Ok(#(200, body)) -> Ok(body)

    Error(session.SessionEnded) -> Error(Expired)

    Ok(#(status, body)) -> {
      let problem = refusal(body)

      case status, problem.reason {
        401, Refused(error: "AuthenticationFailed", ..)
        | 401, Refused(error: "ExpiredToken", ..)
        -> Error(Expired)
        _, _ -> Error(Failed(problem:))
      }
    }

    Error(session.SignInRejected)
    | Error(session.NothingStored)
    | Error(session.Failed(_)) -> Error(Failed(from_server(Unreachable)))
  }
}

fn optional_handle(
  next: fn(Option(Handle)) -> Decoder(value),
) -> Decoder(value) {
  decode.optional_field("handle", None, decode.optional(handle.decoder()), next)
}

fn optional_text(
  name: String,
  next: fn(Option(String)) -> Decoder(answer),
) -> Decoder(answer) {
  decode.optional_field(name, None, decode.optional(decode.string), next)
}

fn backup_codes_decoder() -> Decoder(List(String)) {
  decode.at(["backupCodes"], decode.list(decode.string))
}

fn command_returning(
  name: String,
  body: Json,
  decoder: Decoder(answer),
) -> Command(answer) {
  Command(path: "/xrpc/" <> name, body: json.to_string(body), read: fn(answer) {
    json.parse(answer, decoder)
    |> result.replace_error(from_server(NotUnderstood))
  })
}

fn command(name: String, body: Json) -> Command(Nil) {
  Command(path: "/xrpc/" <> name, body: json.to_string(body), read: fn(_) {
    Ok(Nil)
  })
}

fn query(
  name: String,
  parameters: List(#(String, String)),
  decoder: Decoder(answer),
) -> Query(answer) {
  let path = case parameters {
    [] -> "/xrpc/" <> name
    [_, ..] -> "/xrpc/" <> name <> "?" <> uri.query_to_string(parameters)
  }

  Query(path:, decoder:)
}
