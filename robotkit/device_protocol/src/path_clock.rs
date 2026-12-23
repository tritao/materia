//! Allocation-free publication clock. The three equal box filters match
//! TrajectoryKit's continuous C++ filter, including its cubic rate intervals.
//! Board code evaluates an interval at step cadence and advances the filter at
//! owner cadence. No polynomial composition or per-axis speed clipping is used.
//!
//! Rate k is a causal C2 response to owner-sampled requests in [0, 1]. The
//! source derivatives therefore use v*k, a*k^2 + v*k_dot, and
//! j*k^3 + 3*a*k*k_dot + v*k_ddot. Publication admission must certify all
//! three terms against physical limits, with a binary64 arithmetic reserve.
//! The filter uses O(MAX) fixed storage and O(width) work per owner interval;
//! evaluating within that interval is constant work at step cadence.

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Jet {
    pub rate: f64,
    pub first: f64,
    pub second: f64,
    pub third: f64,
}
#[derive(Clone, Copy, Debug)]
pub struct RateCurve {
    pub rate: [f64; 4],
    pub period_ns: u64,
}
impl RateCurve {
    fn value<const N: usize>(mut controls: [f64; N], u: f64) -> f64 {
        for n in (2..=N).rev() {
            for i in 0..n - 1 {
                controls[i] = (1.0 - u) * controls[i] + u * controls[i + 1];
            }
        }
        controls[0]
    }
    pub fn evaluate(&self, u: f64) -> Option<(Jet, f64)> {
        if !u.is_finite()
            || !(0.0..=1.0).contains(&u)
            || self.period_ns == 0
            || self
                .rate
                .iter()
                .any(|x| !x.is_finite() || !(0.0..=1.0).contains(x))
        {
            return None;
        }
        let seconds = self.period_ns as f64 * 1e-9;
        let mut first = [0.0; 3];
        let mut second = [0.0; 2];
        let mut integral = [0.0; 5];
        for (i, slot) in first.iter_mut().enumerate() {
            *slot = 3.0 * (self.rate[i + 1] - self.rate[i]) / seconds;
        }
        for i in 0..2 {
            second[i] = 2.0 * (first[i + 1] - first[i]) / seconds;
        }
        for i in 0..4 {
            integral[i + 1] = integral[i] + self.rate[i] / 4.0;
        }
        Some((
            Jet {
                rate: Self::value(self.rate, u),
                first: Self::value(first, u),
                second: Self::value(second, u),
                third: (second[1] - second[0]) / seconds,
            },
            Self::value(integral, u) * self.period_ns as f64,
        ))
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct TickCursor {
    pub whole_ticks: u64,
    pub fraction_ticks: f64,
}
impl TickCursor {
    pub fn new(origin: u64) -> Self {
        Self {
            whole_ticks: origin,
            fraction_ticks: 0.0,
        }
    }
    pub fn advance(&mut self, relative_ticks: f64) -> bool {
        if !relative_ticks.is_finite()
            || relative_ticks < 0.0
            || !self.fraction_ticks.is_finite()
            || !(0.0..1.0).contains(&self.fraction_ticks)
        {
            return false;
        }
        let sum = relative_ticks + self.fraction_ticks;
        if !sum.is_finite() || sum >= 18446744073709551616.0 {
            return false;
        }
        let integer = sum as u64;
        let Some(next) = self.whole_ticks.checked_add(integer) else {
            return false;
        };
        self.whole_ticks = next;
        self.fraction_ticks = sum - integer as f64;
        true
    }
}

/// Allocation-free binary64 counterpart of the certified three-box C++ filter.
/// MAX is a board memory limit; a published width above it must be refused.
pub struct RateFilter<const MAX: usize> {
    width: usize,
    remaining: u32,
    period_ns: u64,
    seconds: f64,
    target: f64,
    head: usize,
    history: [[f64; MAX]; 3],
    sample: [[u32; MAX]; 3],
    mean: [[u32; MAX]; 3],
    mean_last: u32,
    sample_denominator: u64,
    mean_denominator: u64,
}
impl<const MAX: usize> RateFilter<MAX> {
    fn cube(n: i64) -> i64 {
        n * n * n
    }
    fn fourth(n: i64) -> i64 {
        let s = n * n;
        s * s
    }
    // The cumulative cubic and primitive quartic of three equal boxes.
    // Integer finite differences keep every weight nonnegative. At width
    // <=8192 the normalization sums are <2^53 and the intermediates fit i64.
    fn cumulative(&self, m: i64) -> i64 {
        let n = self.width as i64;
        if m <= 0 {
            0
        } else if m >= 3 * n {
            6 * Self::cube(n)
        } else if m <= n {
            Self::cube(m)
        } else if m <= 2 * n {
            Self::cube(m) - 3 * Self::cube(m - n)
        } else {
            6 * Self::cube(n) - Self::cube(3 * n - m)
        }
    }
    fn primitive(&self, m: i64) -> i64 {
        let n = self.width as i64;
        if m <= 0 {
            0
        } else if m <= n {
            Self::fourth(m)
        } else if m <= 2 * n {
            Self::fourth(m) - 3 * Self::fourth(m - n)
        } else if m <= 3 * n {
            Self::fourth(m) - 3 * Self::fourth(m - n) + 3 * Self::fourth(m - 2 * n)
        } else {
            24 * Self::cube(n) * m - 36 * Self::fourth(n)
        }
    }
    fn density(&self, m: i64) -> i64 {
        let n = self.width as i64;
        if m <= 0 || m >= 3 * n {
            0
        } else if m <= n {
            m * m
        } else if m <= 2 * n {
            -2 * m * m + 6 * n * m - 3 * n * n
        } else {
            (3 * n - m) * (3 * n - m)
        }
    }
    fn density_derivative(&self, m: i64) -> i64 {
        let n = self.width as i64;
        if m <= n {
            m
        } else if m <= 2 * n {
            3 * n - 2 * m
        } else {
            m - 3 * n
        }
    }
    fn curve_weights(&self, m: i64) -> [i64; 4] {
        let left = self.cumulative(m) - self.cumulative(m - 1);
        let right = self.cumulative(m + 1) - self.cumulative(m);
        [
            left,
            left + self.density(m) - self.density(m - 1),
            right - self.density(m + 1) + self.density(m),
            right,
        ]
    }
    fn history(&self, index: usize) -> f64 {
        self.history[index / MAX][index % MAX]
    }
    fn past(&self, periods: usize) -> f64 {
        self.history((self.head + 3 * self.width - periods) % (3 * self.width))
    }
    pub fn new(width: usize, period_ns: u64, initial: f64) -> Option<Self> {
        if width == 0
            || width > 8192
            || width > MAX
            || period_ns == 0
            || period_ns > (i64::MAX as u64) / (3 * width as u64)
            || !initial.is_finite()
            || !(0.0..=1.0).contains(&initial)
        {
            return None;
        }
        let mut result = Self {
            width,
            remaining: 0,
            period_ns,
            seconds: width as f64 * period_ns as f64 * 1e-9,
            target: initial,
            head: 0,
            history: [[initial; MAX]; 3],
            sample: [[0; MAX]; 3],
            mean: [[0; MAX]; 3],
            mean_last: 0,
            sample_denominator: 6 * Self::cube(width as i64) as u64,
            mean_denominator: 24 * Self::cube(width as i64) as u64,
        };
        let count = 3 * width;
        let mut sample_sum = 0u64;
        let mut mean_sum = 0u64;
        let mut curve_sums = [0u64; 4];
        for m in 0..count {
            let value =
                u32::try_from(result.cumulative(m as i64 + 1) - result.cumulative(m as i64))
                    .ok()?;
            result.sample[m / MAX][m % MAX] = value;
            sample_sum += value as u64;
        }
        for m in 0..=count {
            let t = m as i64;
            let value = u32::try_from(
                result.primitive(t + 1) + result.primitive(t - 1) - 2 * result.primitive(t),
            )
            .ok()?;
            if m == count {
                result.mean_last = value;
            } else {
                result.mean[m / MAX][m % MAX] = value;
            }
            mean_sum += value as u64;
            for (i, w) in result.curve_weights(t).iter().enumerate() {
                curve_sums[i] += u32::try_from(*w).ok()? as u64;
            }
        }
        if sample_sum != result.sample_denominator
            || mean_sum != result.mean_denominator
            || curve_sums.iter().any(|x| *x != result.sample_denominator)
        {
            return None;
        }
        Some(result)
    }
    pub fn request(&mut self, rate: f64) -> bool {
        if !rate.is_finite() || !(0.0..=1.0).contains(&rate) {
            return false;
        }
        if rate != self.target {
            self.target = rate;
            self.remaining = (3 * self.width) as u32;
        }
        true
    }
    pub fn settled(&self) -> bool {
        self.remaining == 0
    }
    pub fn target(&self) -> f64 {
        self.target
    }
    pub fn stop_support_ns(&self) -> u64 {
        let span = 3 * self.width as u64 * self.period_ns;
        span / 2 + span % 2
    }
    pub fn reset_at_rest(&mut self, rate: f64) -> bool {
        if !rate.is_finite() || !(0.0..=1.0).contains(&rate) {
            return false;
        }
        self.history = [[rate; MAX]; 3];
        self.target = rate;
        self.remaining = 0;
        self.head = 0;
        true
    }
    pub fn interval(&self) -> RateCurve {
        if self.settled() {
            return RateCurve {
                rate: [self.target; 4],
                period_ns: self.period_ns,
            };
        }
        let mut rate = [0.0; 4];
        for m in 0..=3 * self.width {
            let input = if m == 0 { self.target } else { self.past(m) };
            let weights = self.curve_weights(m as i64);
            for i in 0..4 {
                rate[i] += weights[i] as f64 * input;
            }
        }
        for value in &mut rate {
            *value /= self.sample_denominator as f64;
        }
        RateCurve {
            rate,
            period_ns: self.period_ns,
        }
    }
    pub fn state(&self) -> Jet {
        if self.settled() {
            return Jet {
                rate: self.target,
                first: 0.0,
                second: 0.0,
                third: 0.0,
            };
        }
        let mut value = 0.0;
        let mut first = 0.0;
        let mut second = 0.0;
        for m in 0..3 * self.width {
            value += self.sample[m / MAX][m % MAX] as f64 * self.past(m + 1);
            if m + 1 < 3 * self.width {
                let change = self.past(m + 1) - self.past(m + 2);
                first += change * self.density(m as i64 + 1) as f64;
                second += change * self.density_derivative(m as i64 + 1) as f64;
            }
        }
        let third = self.target - 3.0 * self.past(self.width) + 3.0 * self.past(2 * self.width)
            - self.past(3 * self.width);
        let n = self.width as f64;
        let t = self.seconds;
        Jet {
            rate: value / self.sample_denominator as f64,
            first: first / (2.0 * n * n * t),
            second: second / (n * t * t),
            third: third / (t * t * t),
        }
    }
    pub fn advance(&mut self) -> f64 {
        if self.settled() {
            return self.target * self.period_ns as f64;
        }
        let count = 3 * self.width;
        let mut integral = self.mean[0][0] as f64 * self.target;
        for m in 1..=count {
            let weight = if m == count {
                self.mean_last
            } else {
                self.mean[m / MAX][m % MAX]
            };
            integral += weight as f64 * self.past(m);
        }
        self.history[self.head / MAX][self.head % MAX] = self.target;
        self.head = (self.head + 1) % count;
        self.remaining -= 1;
        integral / self.mean_denominator as f64 * self.period_ns as f64
    }
}

/// A source clock evaluated at step cadence with rate changes selected only at
/// the next owner boundary. MAX fixes the board's filter storage at compile time.
/// The caller must certify the source and retain complete stop support before
/// enabling this clock; this component does not grant queue admission.
pub struct OwnerClock<const MAX: usize> {
    filter: RateFilter<MAX>,
    curve: RateCurve,
    cursor: TickCursor,
    period_ticks: u64,
    phase_ticks: u64,
    requested_rate: f64,
}

impl<const MAX: usize> OwnerClock<MAX> {
    pub fn new(
        width: usize,
        period_ticks: u64,
        tick_hz: u64,
        source_origin_ticks: u64,
        initial_rate: f64,
    ) -> Option<Self> {
        if period_ticks == 0 || period_ticks > u32::MAX as u64 || tick_hz == 0 {
            return None;
        }
        let numerator = period_ticks as u128 * 1_000_000_000u128;
        if !numerator.is_multiple_of(tick_hz as u128) {
            return None;
        }
        let period_ns = numerator / tick_hz as u128;
        if period_ns == 0 || period_ns > 1_000_000_000 {
            return None;
        }
        let filter = RateFilter::new(width, period_ns as u64, initial_rate)?;
        let curve = filter.interval();
        Some(Self {
            filter,
            curve,
            cursor: TickCursor::new(source_origin_ticks),
            period_ticks,
            phase_ticks: 0,
            requested_rate: initial_rate,
        })
    }

    /// Requests coalesce without changing the interval already executing.
    pub fn request(&mut self, rate: f64) -> bool {
        if !rate.is_finite() || !(0.0..=1.0).contains(&rate) {
            return false;
        }
        self.requested_rate = rate;
        true
    }
    pub fn cursor(&self) -> TickCursor {
        self.cursor
    }
    pub fn requested_rate(&self) -> f64 {
        self.requested_rate
    }
    pub fn width_periods(&self) -> usize {
        self.filter.width
    }
    pub fn period_ticks(&self) -> u64 {
        self.period_ticks
    }
    pub fn phase_ticks(&self) -> u64 {
        self.phase_ticks
    }
    pub fn stop_support_ticks(&self) -> u64 {
        let span = 3 * self.filter.width as u64 * self.period_ticks;
        span / 2 + span % 2
    }
    pub fn settled(&self) -> bool {
        self.filter.settled() && self.filter.target() == self.requested_rate
    }
    pub fn state(&self) -> Jet {
        if self.phase_ticks == 0 {
            self.filter.state()
        } else {
            self.curve
                .evaluate(self.phase_ticks as f64 / self.period_ticks as f64)
                .unwrap()
                .0
        }
    }

    /// Caller proves there is no executable geometry and physical V/A are zero.
    /// Preserve the exact cursor; a future rest-start source consumes retained
    /// feed without a spurious idle-to-feed ramp or a dummy trajectory.
    pub(crate) fn reset_at_rest(&mut self, rate:f64) -> bool {
        let Some(filter)=RateFilter::new(self.filter.width,self.filter.period_ns,rate) else {return false;};
        self.curve=filter.interval();self.filter=filter;
        self.phase_ticks=0;self.requested_rate=rate;
        true
    }

    /// At most one owner's elapsed time per call. A missed owner deadline or
    /// exhausted integer clock is refused before any state changes. There is
    /// no extrapolation of an uncertified interval after a missed deadline.
    pub fn advance(&mut self, elapsed_ticks: u64) -> Option<Jet> {
        if elapsed_ticks > self.period_ticks
            || self.cursor.whole_ticks.checked_add(elapsed_ticks).is_none()
        {
            return None;
        }
        let mut remaining = elapsed_ticks;
        while remaining != 0 {
            if self.phase_ticks == 0 {
                self.filter.request(self.requested_rate);
                self.curve = self.filter.interval();
            }
            let take = remaining.min(self.period_ticks - self.phase_ticks);
            let left = self.phase_ticks as f64 / self.period_ticks as f64;
            let right = (self.phase_ticks + take) as f64 / self.period_ticks as f64;
            let advance_ticks = if self.curve.rate.iter().all(|k| *k == self.curve.rate[0]) {
                // A constant interval needs no quartic evaluation. Preserve
                // exact representable increments (including full and half feed)
                // at every step tick, rather than subtracting two integrals.
                self.curve.rate[0] * take as f64
            } else {
                let advance_ns = self.curve.evaluate(right)?.1 - self.curve.evaluate(left)?.1;
                advance_ns * (self.period_ticks as f64 / self.curve.period_ns as f64)
            };
            if !self.cursor.advance(advance_ticks) {
                return None;
            }
            self.phase_ticks += take;
            remaining -= take;
            if self.phase_ticks == self.period_ticks {
                self.filter.advance();
                self.phase_ticks = 0;
            }
        }
        Some(self.state())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn no_std_constant_and_invalid_requests() {
        for rate in [0.0, 0.5, 1.0] {
            let mut filter = RateFilter::<64>::new(60, 1_000_000, rate).unwrap();
            assert_eq!(filter.advance(), rate * 1_000_000.0);
            for invalid in [-0.001, 1.001, f64::NAN, f64::INFINITY] {
                assert!(!filter.request(invalid));
                assert_eq!(filter.target(), rate);
            }
            assert_eq!(filter.interval().evaluate(0.37).unwrap().0.rate, rate);
        }
        assert!(RateFilter::<64>::new(0, 1, 1.0).is_none());
        assert!(RateFilter::<64>::new(65, 1, 1.0).is_none());
        assert!(RateFilter::<64>::new(1, u64::MAX, 1.0).is_none());
    }
    #[test]
    fn stop_integral_and_exact_settling() {
        for width in [1, 2, 5, 60] {
            let mut filter = RateFilter::<64>::new(width, 1_000_000, 1.0).unwrap();
            assert!(filter.request(0.0));
            let mut sum = 0.0;
            for _ in 0..3 * width {
                let curve = filter.interval();
                let (left, _) = curve.evaluate(0.0).unwrap();
                let (right, integral) = curve.evaluate(1.0).unwrap();
                assert!((0.0..=1.0).contains(&left.rate) && (0.0..=1.0).contains(&right.rate));
                let advance = filter.advance();
                assert!((advance - integral).abs() < 1e-7);
                sum += advance;
            }
            assert!(filter.settled());
            assert_eq!(filter.state().rate, 0.0);
            assert!((sum - 1.5 * width as f64 * 1_000_000.0).abs() < 1e-6);
            assert!(sum <= filter.stop_support_ns() as f64 + 1e-6);
        }
    }
    #[test]
    fn translated_cursor_and_atomic_overflow() {
        let mut low = TickCursor::new(0);
        let mut high = TickCursor::new(1u64 << 62);
        for _ in 0..10000 {
            assert!(low.advance(0.0625));
            assert!(high.advance(0.0625));
        }
        assert_eq!(high.whole_ticks - (1u64 << 62), low.whole_ticks);
        assert_eq!(high.fraction_ticks, low.fraction_ticks);
        let mut end = TickCursor::new(u64::MAX);
        let before = end;
        assert!(!end.advance(1.0));
        assert_eq!(end, before);
        assert!(!end.advance(f64::NAN));
        assert_eq!(end, before);
    }
}
