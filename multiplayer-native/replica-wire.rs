use std::io::{self, Read};
use std::net::TcpStream;

pub const SIZE: usize = 24;
pub const CONTROL_SIZE: usize = 12;
pub const STATE_SIZE: usize = SIZE + 4;

const ENTRY_SIZE: usize = 16;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Control {
    Join { udp_port: u16 },
    Spawn { entity: u32, appearance: u32 },
    Remove { entity: u32 },
    Entry { xyz: [f32; 3] },
}

#[derive(Default)]
pub struct ControlReader {
    bytes: [u8; ENTRY_SIZE],
    used: usize,
}

impl ControlReader {
    pub fn poll(&mut self, stream: &mut TcpStream) -> io::Result<Option<Control>> {
        let expected = if self.used >= CONTROL_SIZE && &self.bytes[..4] == b"D6E2" {
            ENTRY_SIZE
        } else {
            CONTROL_SIZE
        };
        match stream.read(&mut self.bytes[self.used..expected]) {
            Ok(0) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Ok(count) => self.used += count,
            Err(error)
                if matches!(
                    error.kind(),
                    io::ErrorKind::WouldBlock | io::ErrorKind::Interrupted
                ) =>
            {
                return Ok(None);
            }
            Err(error) => return Err(error),
        }
        let length = if self.used >= CONTROL_SIZE && &self.bytes[..4] == b"D6E2" {
            ENTRY_SIZE
        } else {
            CONTROL_SIZE
        };
        if self.used < length {
            return Ok(None);
        }
        self.used = 0;
        Control::decode(&self.bytes[..length])
            .map(Some)
            .ok_or(io::ErrorKind::InvalidData.into())
    }
}

impl Control {
    pub fn decode(bytes: &[u8]) -> Option<Self> {
        if bytes.len() == ENTRY_SIZE && &bytes[..4] == b"D6E2" {
            let xyz =
                [4, 8, 12].map(|at| f32::from_le_bytes(bytes[at..at + 4].try_into().unwrap()));
            return valid_position(xyz).then_some(Self::Entry { xyz });
        }
        if bytes.len() != CONTROL_SIZE {
            return None;
        }
        let value = u32::from_le_bytes(bytes[4..8].try_into().ok()?);
        let extra = u32::from_le_bytes(bytes[8..12].try_into().ok()?);
        match &bytes[..4] {
            b"D6J2" if value != 0 && extra == 0 => Some(Self::Join {
                udp_port: value.try_into().ok()?,
            }),
            b"D6C2" if value != 0 => Some(Self::Spawn {
                entity: value,
                appearance: extra,
            }),
            b"D6R2" if value != 0 && extra == 0 => Some(Self::Remove { entity: value }),
            _ => None,
        }
    }

    pub fn encode(self) -> Vec<u8> {
        let (tag, value, extra) = match self {
            Self::Join { udp_port } => (b"D6J2", u32::from(udp_port), 0),
            Self::Spawn { entity, appearance } => (b"D6C2", entity, appearance),
            Self::Remove { entity } => (b"D6R2", entity, 0),
            Self::Entry { xyz } => {
                let mut bytes = Vec::with_capacity(ENTRY_SIZE);
                bytes.extend_from_slice(b"D6E2");
                for axis in xyz {
                    bytes.extend_from_slice(&axis.to_le_bytes());
                }
                return bytes;
            }
        };
        let mut bytes = Vec::with_capacity(CONTROL_SIZE);
        bytes.extend_from_slice(tag);
        bytes.extend_from_slice(&value.to_le_bytes());
        bytes.extend_from_slice(&extra.to_le_bytes());
        bytes
    }
}

pub fn valid_position(xyz: [f32; 3]) -> bool {
    xyz.iter().all(|value| value.abs() <= 100_000.0)
}

pub fn decode_state(bytes: &[u8]) -> Option<(u32, Snapshot)> {
    if bytes.len() != STATE_SIZE {
        return None;
    }
    let entity = u32::from_le_bytes(bytes[..4].try_into().ok()?);
    (entity != 0).then_some((entity, Snapshot::decode(&bytes[4..])?))
}

pub fn encode_state(entity: u32, snapshot: Snapshot) -> [u8; STATE_SIZE] {
    let mut bytes = [0; STATE_SIZE];
    bytes[..4].copy_from_slice(&entity.to_le_bytes());
    bytes[4..].copy_from_slice(&snapshot.encode());
    bytes
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Snapshot {
    pub sequence: u32,
    pub xyz: [f32; 3],
    pub heading: f32,
}

impl Snapshot {
    pub fn decode(bytes: &[u8]) -> Option<Self> {
        let bytes: &[u8; SIZE] = bytes.try_into().ok()?;
        if &bytes[..4] != b"D6P1" {
            return None;
        }
        let word = |at: usize| u32::from_le_bytes(bytes[at..at + 4].try_into().unwrap());
        let xyz = [8, 12, 16].map(|at| f32::from_bits(word(at)));
        let heading = f32::from_bits(word(20));
        (valid_position(xyz) && heading.abs() <= std::f32::consts::PI).then_some(Self {
            sequence: word(4),
            xyz,
            heading,
        })
    }

    pub fn encode(self) -> [u8; SIZE] {
        let mut bytes = [0; SIZE];
        bytes[..4].copy_from_slice(b"D6P1");
        for (index, value) in [
            self.sequence,
            self.xyz[0].to_bits(),
            self.xyz[1].to_bits(),
            self.xyz[2].to_bits(),
            self.heading.to_bits(),
        ]
        .into_iter()
        .enumerate()
        {
            let start = 4 * (index + 1);
            bytes[start..start + 4].copy_from_slice(&value.to_le_bytes());
        }
        bytes
    }

    pub fn follows(self, prior: Self) -> bool {
        let delta = self.sequence.wrapping_sub(prior.sequence);
        (1..=i32::MAX as u32).contains(&delta)
    }
}
