package main

import (
	"errors"

	"mosquitomarchy.local/mosquitomixbay-tui/drivers"
)

type liveSession struct {
	live    bool
	online  bool
	dataGen int
	last    drivers.Status
}

func (s *liveSession) selectDevice() {
	s.live = false
	s.online = false
	s.dataGen++
	s.last = drivers.Status{}
}

func (s *liveSession) beginRead() int { return s.dataGen }

func (s *liveSession) wrote() { s.dataGen++ }

func (s *liveSession) canWrite() bool { return !s.live || s.online }

func (s *liveSession) apply(msg statusMsg) (drivers.Status, bool) {
	if msg.quiet && msg.gen != s.dataGen {
		return drivers.Status{}, false
	}
	if msg.err != nil {
		if !errors.Is(msg.err, drivers.ErrOffline) || !s.live {
			return drivers.Status{}, false
		}
		s.online = false
		st := s.last
		st.Online = false
		st.Note = "interface offline — last known values; retrying"
		return st, true
	}
	if msg.demo {
		if s.live {
			return drivers.Status{}, false
		}
		s.last = msg.status
		return msg.status, true
	}
	s.live = true
	s.online = msg.status.Online
	s.last = msg.status
	return msg.status, true
}
