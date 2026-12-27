//! What is kept between starts: the person's choice and the way that worked. A small text file, "name=value" lines.
use crate::probe::Found;
use crate::split::Way;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Mode { Auto, Always, Off }
impl Mode {
    pub fn code(self) -> &'static str { match self { Mode::Auto => "auto", Mode::Always => "always", Mode::Off => "off" } }
    pub fn from_code(s: &str) -> Option<Mode> { [Mode::Auto, Mode::Always, Mode::Off].into_iter().find(|m| m.code() == s) }
}

/// The network must open by itself at this many starts in a row before the help is dropped: people change networks,
/// and without this the app would restart itself at every other start.
pub const OPEN_STARTS: u8 = 3;

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct Memory {
    pub mode: Mode,
    /// Some: this network needed help, and this way worked
    pub way: Option<Way>,
    pub opened: u8,
    /// the go-between's port, kept so that the windows' flags stay the same
    pub port: u16,
    /// the port in the windows' flags at the last start (0: none) and the process that had them
    pub last_port: u16,
    pub last_pid: u32,
    /// a mark of the windows' other flags at the last start: an update may bring new ones
    pub last_flags: u32,
}
impl Default for Memory {
    fn default() -> Self { Memory { mode: Mode::Auto, way: None, opened: 0, port: 0, last_port: 0, last_pid: 0, last_flags: 0 } }
}

impl Memory {
    /// Anything unknown or broken is left out: the app then starts as if for the first time.
    pub fn parse(text: &str) -> Memory {
        let mut m = Memory::default();
        for (k, v) in text.lines().filter_map(|l| l.trim().split_once('=')) {
            match k {
                "mode" => m.mode = Mode::from_code(v).unwrap_or(m.mode),
                "way" => m.way = Way::from_code(v).filter(|w| *w != Way::None),
                "opened" => m.opened = v.parse().unwrap_or(0),
                "port" => m.port = v.parse().unwrap_or(0),
                "last_port" => m.last_port = v.parse().unwrap_or(0),
                "last_pid" => m.last_pid = v.parse().unwrap_or(0),
                "last_flags" => m.last_flags = v.parse().unwrap_or(0),
                _ => {}
            }
        }
        m
    }
    pub fn text(&self) -> String {
        format!("mode={}\nway={}\nopened={}\nport={}\nlast_port={}\nlast_pid={}\nlast_flags={}\n", self.mode.code(), self.way.map_or("", Way::code), self.opened, self.port, self.last_port, self.last_pid, self.last_flags)
    }
    /// The way to start with; None: no help, everything as without this module. In "auto" a system proxy is left alone.
    pub fn start_with(&self, system_proxy: bool) -> Option<Way> {
        match self.mode {
            Mode::Off => None,
            Mode::Always => Some(self.way.unwrap_or(Way::Both)),
            Mode::Auto => self.way.filter(|_| !system_proxy),
        }
    }
    pub fn learn(&mut self, found: Found) {
        match found {
            Found::Open if self.way.is_some() => {
                self.opened += 1;
                if self.opened >= OPEN_STARTS { self.way = None; self.opened = 0; }
            }
            Found::Closed { way, .. } => { self.opened = 0; if way.is_some() { self.way = way; } }
            Found::Open | Found::Offline => {}
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const HELPED: Found = Found::Closed { way: Some(Way::Both), covers: true };

    #[test]
    fn what_is_written_is_read_back() {
        let m = Memory { mode: Mode::Always, way: Some(Way::Late), opened: 2, port: 50123, last_port: 50123, last_pid: 77, last_flags: 9 };
        assert_eq!(Memory::parse(&m.text()), m);
        assert_eq!(Memory::parse(&Memory::default().text()), Memory::default());
    }
    #[test]
    fn a_broken_file_is_a_first_start() {
        for t in ["", "\u{0}\u{0}", "mode=maybe\nway=none\nport=99999\nopened=-1\nlast_pid=x", "way=both both"] { assert_eq!(Memory::parse(t), Memory::default(), "{t:?}"); }
    }
    #[test]
    fn who_starts_with_help() {
        let with = |mode, way| Memory { mode, way, ..Memory::default() };
        assert_eq!(with(Mode::Auto, None).start_with(false), None);
        assert_eq!(with(Mode::Auto, Some(Way::Late)).start_with(false), Some(Way::Late));
        assert_eq!(with(Mode::Auto, Some(Way::Late)).start_with(true), None, "a system proxy is not broken");
        assert_eq!(with(Mode::Always, None).start_with(true), Some(Way::Both));
        assert_eq!(with(Mode::Off, Some(Way::Both)).start_with(false), None);
    }
    #[test]
    fn help_is_dropped_only_after_three_open_starts_in_a_row() {
        let mut m = Memory::default();
        m.learn(Found::Open); assert_eq!(m, Memory::default(), "an open network is remembered as nothing");
        m.learn(HELPED); assert_eq!(m.way, Some(Way::Both));
        m.learn(Found::Open); m.learn(Found::Open); m.learn(HELPED); assert_eq!(m.opened, 0);
        m.learn(Found::Open); m.learn(Found::Offline); m.learn(Found::Open); assert_eq!(m.way, Some(Way::Both));
        m.learn(Found::Closed { way: None, covers: false }); assert_eq!((m.way, m.opened), (Some(Way::Both), 0), "a way that worked is not forgotten");
        for _ in 0..3 { m.learn(Found::Open); }
        assert_eq!((m.way, m.opened), (None, 0));
    }
}
