package meters

import (
	"strconv"
	"time"
)

const ClipThreshold = 0.99

const ClipHold = 2 * time.Second

func IsClip(v float64) bool { return v >= ClipThreshold }

type ClipTracker struct {
	until map[string]time.Time
}

func NewClipTracker() *ClipTracker { return &ClipTracker{until: map[string]time.Time{}} }

func clipKey(key string, ch int) string { return key + ":" + strconv.Itoa(ch) }

func (c *ClipTracker) Update(snap Snapshot, now time.Time) {
	if c == nil {
		return
	}
	if c.until == nil {
		c.until = map[string]time.Time{}
	}
	for key, until := range c.until {
		if !now.Before(until) {
			delete(c.until, key)
		}
	}
	if _, ok := snap.Peaks[KeyInput]; ok {
		mark(c, KeyInput, snap.Peaks[KeyInput], now)
	}
	if _, ok := snap.Peaks[KeyPlayback]; ok {
		mark(c, KeyPlayback, snap.Peaks[KeyPlayback], now)
	}
	mark(c, KeyInput, snap.Input, now)
	mark(c, KeyPlayback, snap.Playback, now)
}

func mark(c *ClipTracker, key string, vals []float64, now time.Time) {
	for ch, v := range vals {
		if IsClip(v) {
			c.until[clipKey(key, ch)] = now.Add(ClipHold)
		}
	}
}

func (c *ClipTracker) Active(key string, ch int, now time.Time) bool {
	if c == nil || c.until == nil {
		return false
	}
	until, ok := c.until[clipKey(key, ch)]
	return ok && now.Before(until)
}

func (c *ClipTracker) Reset() {
	if c == nil {
		return
	}
	c.until = map[string]time.Time{}
}
