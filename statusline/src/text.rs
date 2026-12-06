//! Terminal text: colours, display width and cutting a line to fit. The grid
//! lines up only if width counts what the terminal draws, not bytes or chars.

use unicode_width::UnicodeWidthChar;

pub const CYAN: &str = "\x1b[96m";
pub const YELLOW: &str = "\x1b[33m";
pub const GREEN: &str = "\x1b[92m";
pub const MAGENTA: &str = "\x1b[95m";
pub const ORANGE: &str = "\x1b[38;5;208m";
pub const RED: &str = "\x1b[91m";
pub const WHITE: &str = "\x1b[97m";
pub const DIM: &str = "\x1b[2m";
pub const R: &str = "\x1b[0m";
pub const RAMP: [u8; 11] = [46, 82, 118, 154, 190, 226, 220, 214, 208, 202, 196];
pub const BARS: [char; 8] = ['▁', '▂', '▃', '▄', '▅', '▆', '▇', '█'];
pub const SEP: &str = " \x1b[2m│\x1b[0m ";

/// A 256-colour foreground escape.
pub fn c256(n: u8) -> String {
    format!("\x1b[38;5;{n}m")
}

/// RAMP colour for a 0-100 percentage, green low to red high.
pub fn pct_color(p: i64) -> String {
    c256(ramp(p * 10 / 100))
}

/// RAMP entry at `i`, clamped to the ends.
pub fn ramp(i: i64) -> u8 {
    RAMP[i.clamp(0, RAMP.len() as i64 - 1) as usize]
}

/// Outside text with every C0/C1 control removed, so it can't reach the terminal as an escape.
pub fn clean(s: &str) -> String {
    s.chars()
        .filter(|&c| !matches!(c, '\u{0}'..='\u{1f}' | '\u{7f}'..='\u{9f}'))
        .collect()
}

// Length in bytes of an SGR escape (ESC [ digits/; m) starting at s[i..], if one does.
fn sgr_len(s: &str, i: usize) -> Option<usize> {
    let b = s.as_bytes();
    if b.get(i) != Some(&0x1b) || b.get(i + 1) != Some(&b'[') {
        return None;
    }
    let mut j = i + 2;
    while let Some(&c) = b.get(j) {
        match c {
            b'0'..=b'9' | b';' => j += 1,
            b'm' => return Some(j + 1 - i),
            _ => return None,
        }
    }
    None
}

fn char_width(c: char) -> usize {
    if c == '\u{fe0f}' {
        return 0;
    }
    c.width().unwrap_or(1)
}

/// Columns `s` takes on screen, escapes excluded.
pub fn width(s: &str) -> usize {
    let mut w = 0;
    let mut i = 0;
    while i < s.len() {
        if let Some(n) = sgr_len(s, i) {
            i += n;
            continue;
        }
        let Some(c) = s[i..].chars().next() else {
            break;
        };
        w += char_width(c);
        i += c.len_utf8();
    }
    w
}

/// `s` cut to `limit` columns, ending in "…" when anything was dropped.
pub fn truncate(s: &str, limit: usize) -> String {
    if width(s) <= limit {
        return s.to_string();
    }
    let mut out = String::new();
    let (mut w, mut i) = (0, 0);
    while i < s.len() {
        if let Some(n) = sgr_len(s, i) {
            out.push_str(&s[i..i + n]);
            i += n;
            continue;
        }
        let Some(c) = s[i..].chars().next() else {
            break;
        };
        let cw = char_width(c);
        if w + cw + 1 > limit {
            break;
        }
        out.push(c);
        w += cw;
        i += c.len_utf8();
    }
    out.push_str(R);
    out.push('…');
    out
}

/// `s` padded with spaces to `w` columns.
pub fn pad(s: &str, w: usize) -> String {
    let mut out = s.to_string();
    out.push_str(&" ".repeat(w.saturating_sub(width(s))));
    out
}

/// `s` right-justified in `w` columns.
pub fn rjust(s: &str, w: usize) -> String {
    format!("{}{s}", " ".repeat(w.saturating_sub(width(s))))
}

/// A duration as 45s, 3m07s or 2h05m.
pub fn fmt_dur(secs: f64) -> String {
    let s = secs as i64;
    if s >= 3600 {
        format!("{}h{:02}m", s / 3600, s % 3600 / 60)
    } else if s >= 60 {
        format!("{}m{:02}s", s / 60, s % 60)
    } else {
        format!("{s}s")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Escapes take no columns, or every cell after a coloured one drifts right.
    #[test]
    fn width_skips_escapes_and_counts_wide_glyphs() {
        assert_eq!(width(&format!("{CYAN}SK:{R} 18🌐")), 8);
        assert_eq!(width("⎇ main"), 6);
    }

    /// A cut line ends at exactly the limit, with the reset before the ellipsis.
    #[test]
    fn truncate_fits_the_limit() {
        let t = truncate(&format!("{CYAN}abcdefghij{R}"), 5);
        assert_eq!(width(&t), 5, "cut line is {t:?}");
        assert!(t.ends_with(&format!("{R}…")), "no reset before …: {t:?}");
    }

    /// Model names and file names come from outside; an ESC or BEL in them is an escape.
    #[test]
    fn clean_strips_controls() {
        assert_eq!(clean("x\u{1b}]0;pwned\u{7}"), "x]0;pwned");
    }

    #[test]
    fn fmt_dur_units() {
        assert_eq!(fmt_dur(45.9), "45s");
        assert_eq!(fmt_dur(187.0), "3m07s");
        assert_eq!(fmt_dur(7500.0), "2h05m");
    }
}
