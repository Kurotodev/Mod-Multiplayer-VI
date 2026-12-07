use std::io::{self, Write};
use std::net::{Ipv4Addr, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::time::{Duration, Instant};

#[path = "replica-wire.rs"]
mod wire;
use wire::{Control, ControlReader, Snapshot, encode_state, valid_position};

const MAX_PLAYERS: usize = 2;
const TIMEOUT: Duration = Duration::from_secs(2);
const WORLD_TICK: Duration = Duration::from_millis(50);
const DEFAULT_APPEARANCE: u32 = 0;
const SERVER_PED_ID: u32 = 1;
const USAGE: &str = "usage: replica-relay [port] [--ped x y z heading_radians | --entry x y z]";

struct Entity {
    id: u32,
    snapshot: Snapshot,
    heard: Instant,
}

struct Peer {
    stream: TcpStream,
    control: ControlReader,
    address: Option<SocketAddr>,
    entity: Option<Entity>,
    joined_at: Instant,
    connected: bool,
    entry_pending: bool,
}

fn main() -> Result<(), Box<dyn std::error::Error>> {
    let mut args = std::env::args().skip(1);
    let port = args
        .next()
        .map_or(Ok(36610), |value| value.parse::<u16>())?;
    let (server_ped, entry) = match args.next().as_deref() {
        None => (None, None),
        Some("--ped") => {
            let [x, y, z, heading]: [f32; 4] = args
                .map(|value| value.parse::<f32>())
                .collect::<Result<Vec<_>, _>>()?
                .try_into()
                .map_err(|_| USAGE)?;
            let pose = Snapshot {
                sequence: 0,
                xyz: [x, y, z],
                heading,
            };
            (
                Some(Snapshot::decode(&pose.encode()).ok_or("invalid server ped pose")?),
                None,
            )
        }
        Some("--entry") => {
            let xyz: [f32; 3] = args
                .map(|value| value.parse::<f32>())
                .collect::<Result<Vec<_>, _>>()?
                .try_into()
                .map_err(|_| USAGE)?;
            if !valid_position(xyz) {
                return Err("invalid session entry coordinates".into());
            }
            (None, Some(xyz))
        }
        _ => return Err(USAGE.into()),
    };
    let udp = UdpSocket::bind((Ipv4Addr::LOCALHOST, port))?;
    let tcp = TcpListener::bind(udp.local_addr()?)?;
    tcp.set_nonblocking(true)?;
    udp.set_read_timeout(Some(Duration::from_millis(5)))?;
    println!(
        "Replica server listening on {} TCP + UDP",
        udp.local_addr()?
    );
    if let Some(ped) = server_ped {
        println!("Server spawned ped {SERVER_PED_ID} at {:?}", ped.xyz);
    }
    let mut peers: Vec<Peer> = Vec::with_capacity(MAX_PLAYERS);
    let mut input = [0; u16::MAX as usize];
    let mut next_entity = if server_ped.is_some() {
        SERVER_PED_ID + 1
    } else {
        1
    };
    let mut world_tick = 0_u32;
    let mut next_tick_at = Instant::now();
    loop {
        service_control(&tcp, &mut peers, server_ped.is_some(), entry)?;
        let now = Instant::now();
        if now >= next_tick_at {
            next_tick_at += WORLD_TICK;
            if next_tick_at <= now {
                next_tick_at = now + WORLD_TICK;
            }
            world_tick = world_tick.wrapping_add(1);
            publish_tick(&udp, &peers, server_ped, world_tick);
        }
        let (length, address) = match udp.recv_from(&mut input) {
            Ok(packet) => packet,
            Err(error)
                if matches!(
                    error.kind(),
                    io::ErrorKind::TimedOut
                        | io::ErrorKind::WouldBlock
                        | io::ErrorKind::ConnectionReset
                        | io::ErrorKind::Interrupted
                ) =>
            {
                continue;
            }
            Err(error) => return Err(error.into()),
        };
        if server_ped.is_some() {
            continue;
        }
        let Some(snapshot) = Snapshot::decode(&input[..length]) else {
            continue;
        };
        let Some(owner) = peers
            .iter()
            .position(|p| p.connected && p.address == Some(address))
        else {
            continue;
        };
        if peers[owner].entry_pending
            && let Some([x, y, z]) = entry
        {
            let [px, py, pz] = snapshot.xyz;
            if (px - x).hypot(py - y).hypot(pz - z) > 1.0 {
                continue;
            }
            peers[owner].entry_pending = false;
            println!("Accepted session entry at {:?}", snapshot.xyz);
        }
        let now = Instant::now();
        match &mut peers[owner].entity {
            Some(entity) => {
                if !snapshot.follows(entity.snapshot) {
                    continue;
                }
                entity.snapshot = snapshot;
                entity.heard = now;
            }
            slot @ None => {
                let id = next_entity;
                next_entity = next_entity.checked_add(1).ok_or("entity IDs exhausted")?;
                *slot = Some(Entity {
                    id,
                    snapshot,
                    heard: now,
                });
                broadcast(
                    &mut peers,
                    owner,
                    Control::Spawn {
                        entity: id,
                        appearance: DEFAULT_APPEARANCE,
                    },
                );
                println!("Spawned {id}");
            }
        }
    }
}

fn publish_tick(udp: &UdpSocket, peers: &[Peer], server_ped: Option<Snapshot>, tick: u32) {
    let authored = server_ped.map(|pose| (None, SERVER_PED_ID, pose));
    let players = peers.iter().enumerate().filter_map(|(owner, peer)| {
        let entity = peer.entity.as_ref().filter(|_| peer.connected)?;
        Some((Some(owner), entity.id, entity.snapshot))
    });
    for (owner, entity, mut pose) in authored.into_iter().chain(players) {
        pose.sequence = tick;
        let packet = encode_state(entity, pose);
        for (recipient, peer) in peers.iter().enumerate() {
            if owner != Some(recipient)
                && peer.connected
                && let Some(destination) = peer.address
            {
                let _ = udp.send_to(&packet, destination);
            }
        }
    }
}

fn service_control(
    listener: &TcpListener,
    peers: &mut Vec<Peer>,
    has_server_ped: bool,
    entry: Option<[f32; 3]>,
) -> io::Result<()> {
    let now = Instant::now();
    for slot in 0..peers.len() {
        let peer = &mut peers[slot];
        if !peer.connected {
            continue;
        }
        match peer.control.poll(&mut peer.stream) {
            Ok(Some(Control::Join { udp_port })) if peer.address.is_none() => {
                let address = SocketAddr::new(peer.stream.peer_addr()?.ip(), udp_port);
                if peers
                    .iter()
                    .any(|p| p.connected && p.address == Some(address))
                {
                    peers[slot].connected = false;
                    continue;
                }
                peers[slot].address = Some(address);
                if let Some(xyz) = entry {
                    send(&mut peers[slot], Control::Entry { xyz });
                }
                if has_server_ped {
                    send(
                        &mut peers[slot],
                        Control::Spawn {
                            entity: SERVER_PED_ID,
                            appearance: DEFAULT_APPEARANCE,
                        },
                    );
                }
                for other in 0..peers.len() {
                    if other != slot
                        && peers[other].connected
                        && let Some(entity) = &peers[other].entity
                    {
                        let id = entity.id;
                        send(
                            &mut peers[slot],
                            Control::Spawn {
                                entity: id,
                                appearance: DEFAULT_APPEARANCE,
                            },
                        );
                    }
                }
            }
            Ok(None) => {
                if peer.address.is_none() && now.duration_since(peer.joined_at) >= TIMEOUT {
                    peer.connected = false;
                }
            }
            _ => peer.connected = false,
        }
    }
    for slot in 0..peers.len() {
        let peer = &mut peers[slot];
        if (!peer.connected
            || peer
                .entity
                .as_ref()
                .is_some_and(|entity| now.duration_since(entity.heard) >= TIMEOUT))
            && let Some(entity) = peer.entity.take()
        {
            broadcast(peers, slot, Control::Remove { entity: entity.id });
            println!("Removed {}", entity.id);
        }
    }
    peers.retain(|p| p.connected);
    if let Ok((stream, _)) = listener.accept()
        && peers.len() < MAX_PLAYERS
    {
        stream.set_nonblocking(true)?;
        stream.set_nodelay(true)?;
        peers.push(Peer {
            stream,
            control: ControlReader::default(),
            address: None,
            entity: None,
            joined_at: now,
            connected: true,
            entry_pending: entry.is_some(),
        });
    }
    Ok(())
}

fn broadcast(peers: &mut [Peer], owner: usize, event: Control) {
    for (i, peer) in peers.iter_mut().enumerate() {
        if i != owner {
            send(peer, event);
        }
    }
}

fn send(peer: &mut Peer, event: Control) {
    if peer.connected && peer.address.is_some() && peer.stream.write_all(&event.encode()).is_err() {
        peer.connected = false;
    }
}
