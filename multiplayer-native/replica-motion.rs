use std::collections::VecDeque;
use std::f32::consts::{PI, TAU};
use std::time::{Duration, Instant};

use super::wire::Snapshot;

const PLAYBACK_DELAY: Duration = Duration::from_millis(100);
const TIMEOUT: Duration = Duration::from_millis(1_500);
const MAX_SAMPLES: usize = 16;

#[derive(Default)]
pub struct RemoteMotion {
    samples: VecDeque<(Instant, Snapshot)>,
}

impl RemoteMotion {
    pub fn push(&mut self, at: Instant, snapshot: Snapshot) {
        if let Some((last_at, last)) = self.samples.back() {
            if at.saturating_duration_since(*last_at) >= TIMEOUT {
                self.samples.clear();
            } else if !snapshot.follows(*last) || at <= *last_at {
                return;
            }
        }
        if self.samples.len() == MAX_SAMPLES {
            self.samples.pop_front();
        }
        self.samples.push_back((at, snapshot));
    }

    pub fn sample(&self, now: Instant) -> Option<Snapshot> {
        let &(last_at, last) = self.samples.back()?;
        if now.saturating_duration_since(last_at) >= TIMEOUT {
            return None;
        }
        let target = now.checked_sub(PLAYBACK_DELAY)?;
        let mut earlier = *self.samples.front()?;
        for &later in self.samples.iter().skip(1) {
            if later.0 > target {
                if earlier.0 >= target
                    || later.0 - earlier.0 > Duration::from_millis(350)
                    || distance(earlier.1.xyz, later.1.xyz) > 8.0
                {
                    return Some(earlier.1);
                }
                let amount =
                    (target - earlier.0).as_secs_f32() / (later.0 - earlier.0).as_secs_f32();
                let mut mixed = earlier.1;
                for (axis, &next) in mixed.xyz.iter_mut().zip(later.1.xyz.iter()) {
                    *axis += (next - *axis) * amount;
                }
                mixed.heading = wrap_angle(
                    mixed.heading + angle_difference(mixed.heading, later.1.heading) * amount,
                );
                return Some(mixed);
            }
            earlier = later;
        }
        Some(last)
    }
}

pub fn distance(a: [f32; 3], b: [f32; 3]) -> f32 {
    (a[0] - b[0]).hypot(a[1] - b[1]).hypot(a[2] - b[2])
}

fn wrap_angle(angle: f32) -> f32 {
    (angle + PI).rem_euclid(TAU) - PI
}

pub fn angle_difference(from: f32, to: f32) -> f32 {
    wrap_angle(to - from)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pose(sequence: u32, x: f32, degrees: f32) -> Snapshot {
        Snapshot {
            sequence,
            xyz: [x, 0.0, 0.0],
            heading: degrees.to_radians(),
        }
    }

    #[test]
    fn delayed_position_and_shortest_turn() {
        let start = Instant::now();
        let mut motion = RemoteMotion::default();
        motion.push(start, pose(u32::MAX, 0.0, 179.0));
        motion.push(start + Duration::from_millis(60), pose(0, 0.6, -179.0));
        let middle = motion
            .sample(start + PLAYBACK_DELAY + Duration::from_millis(30))
            .unwrap();
        assert!((middle.xyz[0] - 0.3).abs() < 0.001);
        assert!(angle_difference(middle.heading, PI).abs() < 0.001);
    }

    #[test]
    fn gaps_and_stale_sequences() {
        let start = Instant::now();
        let mut motion = RemoteMotion::default();
        motion.push(start, pose(3, 0.0, 0.0));
        motion.push(start + Duration::from_millis(40), pose(2, 10.0, 0.0));
        motion.push(start + Duration::from_millis(80), pose(4, 50.0, 0.0));
        assert_eq!(
            motion
                .sample(start + PLAYBACK_DELAY + Duration::from_millis(50))
                .unwrap()
                .xyz[0],
            0.0
        );
        assert_eq!(
            motion
                .sample(start + PLAYBACK_DELAY + Duration::from_millis(81))
                .unwrap()
                .xyz[0],
            50.0
        );
        assert!(motion.sample(start + Duration::from_secs(2)).is_none());
        motion.push(start + Duration::from_secs(2), pose(0, 0.0, 0.0));
        assert_eq!(
            motion
                .sample(start + Duration::from_secs(2))
                .unwrap()
                .sequence,
            0
        );
    }

    #[test]
    fn jitter_and_one_lost_packet_keep_motion_between_samples() {
        let start = Instant::now();
        let mut motion = RemoteMotion::default();
        for (sequence, arrival_ms, x) in [(10, 0, 0.0), (11, 58, 0.1), (13, 163, 0.3)] {
            motion.push(
                start + Duration::from_millis(arrival_ms),
                pose(sequence, x, 0.0),
            );
        }
        motion.push(start + Duration::from_millis(174), pose(12, 0.2, 0.0));
        let mut previous = 0.1;
        for tick_ms in [175, 200, 225, 250, 272, 310] {
            let x = motion
                .sample(start + Duration::from_millis(tick_ms))
                .unwrap()
                .xyz[0];
            assert!((previous..=0.3).contains(&x));
            previous = x;
        }
        assert_eq!(previous, 0.3);
    }
}
