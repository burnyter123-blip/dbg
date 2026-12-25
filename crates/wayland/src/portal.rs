//! The ScreenCast portal. The desktop asks the person at the PC which screen
//! may be seen; without that answer there is no stream.

use std::collections::HashMap;
use std::os::fd::OwnedFd;
use std::sync::mpsc::Sender;

use anyhow::{Context, Result, anyhow, bail};
use zbus::blocking::{Connection, Proxy, proxy};
use zbus::names::ErrorName;
use zbus::proxy::CacheProperties;
use zbus::zvariant::{self, ObjectPath, OwnedObjectPath, OwnedValue, Value};

use crate::events::Event;

const SOURCE_TYPE_MONITOR: u32 = 1;
const CURSOR_MODE_EMBEDDED: u32 = 2;

const RESPONSE_SUCCESS: u32 = 0;
const RESPONSE_CANCELLED: u32 = 1;

type Options<'a> = HashMap<&'a str, Value<'a>>;
type Results = HashMap<String, OwnedValue>;

pub struct Sharing {
    pub node_id: u32,
    pub position: Option<(i32, i32)>,
    pub size: Option<(i32, i32)>,
    pipewire_remote: Option<OwnedFd>,
    session: Proxy<'static>,
}

impl Sharing {
    pub fn take_pipewire_remote(&mut self) -> OwnedFd {
        self.pipewire_remote
            .take()
            .expect("the PipeWire remote is only taken once")
    }

    pub fn close(self) -> Result<()> {
        self.session
            .call_method("Close", &())
            .context("closing the screen sharing session")?;
        Ok(())
    }
}

/// Runs on its own thread, because the answer can take minutes. Afterwards the
/// thread watches for the desktop ending the session.
pub fn ask_for_permission(events: Sender<Event>) {
    std::thread::spawn(move || {
        let (sharing, mut closed) = match start_sharing() {
            Ok(started) => started,
            Err(error) => {
                let _ = events.send(Event::PermissionAnswered(Err(error)));
                return;
            }
        };
        let _ = events.send(Event::PermissionAnswered(Ok(sharing)));
        let reason = match closed.next() {
            Some(_) => "screen sharing was ended on the PC",
            None => "the connection to the desktop session was lost",
        };
        let _ = events.send(Event::Failed(reason.to_string()));
    });
}

fn start_sharing() -> Result<(Sharing, proxy::SignalIterator<'static>)> {
    let connection = Connection::session()
        .context("this program does not reach the desktop session (D-Bus session bus)")?;
    let portal = Portal::open(&connection)?;

    let mut created = portal.request("CreateSession", |mut options| {
        options.insert("session_handle_token", "rdbg".into());
        portal.screen_cast.call_method("CreateSession", &(options,))
    })?;
    let session_path: String =
        take(&mut created, "session_handle")?.context("the desktop portal did not create a session")?;
    let session_path = OwnedObjectPath::try_from(session_path)?;
    let session = portal.proxy(session_path.clone().into(), "org.freedesktop.portal.Session")?;
    let closed = session.receive_signal("Closed")?;

    portal.request("SelectSources", |mut options| {
        options.insert("types", SOURCE_TYPE_MONITOR.into());
        options.insert("multiple", false.into());
        options.insert("cursor_mode", CURSOR_MODE_EMBEDDED.into());
        portal
            .screen_cast
            .call_method("SelectSources", &(&session_path, options))
    })?;

    let mut started = portal.request("Start", |options| {
        portal
            .screen_cast
            .call_method("Start", &(&session_path, "", options))
    })?;
    let streams: Vec<(u32, Results)> =
        take(&mut started, "streams")?.context("the desktop portal did not share a screen")?;
    let (node_id, mut properties) = streams
        .into_iter()
        .next()
        .context("the desktop portal did not share a screen")?;

    let remote: zvariant::OwnedFd = portal
        .screen_cast
        .call("OpenPipeWireRemote", &(&session_path, Options::new()))
        .context("the desktop portal did not open the video stream")?;

    let sharing = Sharing {
        node_id,
        position: take(&mut properties, "position")?,
        size: take(&mut properties, "size")?,
        pipewire_remote: Some(remote.into()),
        session,
    };
    Ok((sharing, closed))
}

fn take<T>(results: &mut Results, key: &str) -> Result<Option<T>>
where
    T: TryFrom<OwnedValue, Error = zvariant::Error>,
{
    results
        .remove(key)
        .map(T::try_from)
        .transpose()
        .with_context(|| format!("the desktop portal sent an unexpected {key}"))
}

struct Portal {
    connection: Connection,
    screen_cast: Proxy<'static>,
}

impl Portal {
    fn open(connection: &Connection) -> Result<Self> {
        let screen_cast = desktop_proxy(
            connection,
            ObjectPath::from_static_str("/org/freedesktop/portal/desktop")?,
            "org.freedesktop.portal.ScreenCast",
        )?;
        screen_cast
            .get_property::<u32>("version")
            .map_err(explain_missing_portal)?;
        Ok(Self {
            connection: connection.clone(),
            screen_cast,
        })
    }

    fn proxy(&self, path: ObjectPath<'static>, interface: &'static str) -> Result<Proxy<'static>> {
        desktop_proxy(&self.connection, path, interface)
    }

    /// Portal methods answer with a signal on a request object, whose path is
    /// known beforehand. Listening starts before the call so that no answer is
    /// missed.
    fn request(
        &self,
        method: &str,
        call: impl FnOnce(Options) -> zbus::Result<zbus::Message>,
    ) -> Result<Results> {
        let unique_name = self
            .connection
            .unique_name()
            .context("the session bus did not assign a name")?;
        let sender = unique_name.trim_start_matches(':').replace('.', "_");
        let handle_token = format!("rdbg_{method}");
        let path = format!("/org/freedesktop/portal/desktop/request/{sender}/{handle_token}");
        let request = self.proxy(ObjectPath::try_from(path)?, "org.freedesktop.portal.Request")?;
        let mut responses = request.receive_signal("Response")?;

        call(Options::from([("handle_token", handle_token.into())]))
            .with_context(|| format!("the desktop portal refused {method}"))?;
        let response = responses
            .next()
            .context("the connection to the desktop session was lost")?;
        let (code, results): (u32, Results) = response.body().deserialize()?;
        match code {
            RESPONSE_SUCCESS => Ok(results),
            RESPONSE_CANCELLED => bail!("the person at the PC did not allow the screen to be shared"),
            _ => bail!("the desktop ended the request to share the screen ({method})"),
        }
    }
}

fn desktop_proxy(
    connection: &Connection,
    path: ObjectPath<'static>,
    interface: &'static str,
) -> Result<Proxy<'static>> {
    Ok(proxy::Builder::new(connection)
        .destination("org.freedesktop.portal.Desktop")?
        .path(path)?
        .interface(interface)?
        .cache_properties(CacheProperties::No)
        .build()?)
}

fn explain_missing_portal(error: zbus::Error) -> anyhow::Error {
    let name = match &error {
        zbus::Error::MethodError(name, _, _) => Some(ErrorName::from(name.clone())),
        zbus::Error::FDO(error) => Some(zbus::DBusError::name(error.as_ref()).to_owned()),
        _ => None,
    };
    let explanation = match name.as_deref() {
        Some("org.freedesktop.DBus.Error.ServiceUnknown") => {
            "this desktop has no xdg-desktop-portal, which asks for permission to share the screen"
        }
        Some(
            "org.freedesktop.DBus.Error.UnknownInterface"
            | "org.freedesktop.DBus.Error.UnknownMethod"
            | "org.freedesktop.DBus.Error.InvalidArgs",
        ) => "the desktop portal of this PC cannot share the screen (no ScreenCast interface)",
        _ => "the desktop portal does not answer",
    };
    anyhow!(error).context(explanation)
}
