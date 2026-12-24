package netmount

import (
	"sync"
	"testing"
	"time"

	"github.com/duxlabs-dev/dux-go/files"
	"github.com/stretchr/testify/assert"
	"github.com/stretchr/testify/require"
)

type recorder struct {
	mu     sync.Mutex
	asks   []Ask
	notify chan Ask
}

func (r *recorder) Publish(_ string, data any) {
	ask, ok := data.(Ask)
	if !ok {
		return
	}
	r.mu.Lock()
	r.asks = append(r.asks, ask)
	r.mu.Unlock()
	r.notify <- ask
}

func opService(t *testing.T) (*Service, *recorder) {
	t.Helper()
	bus := &recorder{notify: make(chan Ask, 4)}
	svc := NewService(bus, t.TempDir())
	return svc, bus
}

func TestAskPasswordPublishesTheQuestionAndWaitsForTheAnswer(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("ftp://host/")
	svc.trackOp(op)

	var handled, aborted, anonymous bool
	var password, user, domain string
	var save uint32
	done := make(chan struct{})

	go func() {
		handled, aborted, password, user, domain, anonymous, save, _ = op.AskPassword("Enter password", "ana", "WORK", needPassword|needUsername|savingAllowed)
		close(done)
	}()

	ask := <-bus.notify
	assert.Equal(t, "ask", ask.Kind)
	assert.Equal(t, "password", ask.Type)
	assert.Equal(t, "ftp://host/", ask.URI)
	assert.Equal(t, "ana", ask.DefaultUser)
	assert.Equal(t, "WORK", ask.DefaultDomain)
	assert.True(t, ask.NeedPassword)
	assert.True(t, ask.NeedUsername)
	assert.True(t, ask.CanSave)
	assert.False(t, ask.NeedDomain)
	assert.False(t, ask.CanAnonymous)

	require.NoError(t, svc.Answer(ask.ID, Answer{Password: "hunter2", User: "ana", Save: 2}))
	<-done

	assert.True(t, handled)
	assert.False(t, aborted)
	assert.Equal(t, "hunter2", password)
	assert.Equal(t, "ana", user)
	assert.Empty(t, domain)
	assert.False(t, anonymous)
	assert.Equal(t, uint32(2), save)
}

func TestAskPasswordReportsAnAbort(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("ftp://host/")
	svc.trackOp(op)

	result := make(chan bool, 1)
	go func() {
		_, aborted, _, _, _, _, _, _ := op.AskPassword("Enter password", "", "", needPassword)
		result <- aborted
	}()

	ask := <-bus.notify
	require.NoError(t, svc.Answer(ask.ID, Answer{Abort: true}))
	assert.True(t, <-result)
}

func TestAskQuestionCarriesTheChoices(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("sftp://host/")
	svc.trackOp(op)

	choice := make(chan uint32, 1)
	go func() {
		_, _, picked, _ := op.AskQuestion("Unknown host key", []string{"Log in anyway", "Cancel"})
		choice <- picked
	}()

	ask := <-bus.notify
	assert.Equal(t, "question", ask.Type)
	assert.Equal(t, []string{"Log in anyway", "Cancel"}, ask.Choices)

	require.NoError(t, svc.Answer(ask.ID, Answer{Choice: 1}))
	assert.Equal(t, uint32(1), <-choice)
}

func TestAskGivesUpWhenNobodyAnswers(t *testing.T) {
	previous := askTimeout
	askTimeout = 20 * time.Millisecond
	t.Cleanup(func() { askTimeout = previous })

	svc, _ := opService(t)
	op := svc.newOp("ftp://host/")
	svc.trackOp(op)

	_, aborted, _, _, _, _, _, _ := op.AskPassword("Enter password", "", "", needPassword)
	assert.True(t, aborted)
}

func TestAnswerRejectsQuestionsThatAreGone(t *testing.T) {
	svc, _ := opService(t)
	op := svc.newOp("ftp://host/")
	svc.trackOp(op)

	err := svc.Answer(string(op.path)+"/7", Answer{})
	assert.Equal(t, files.CodeInvalid, files.CodeOf(err))

	err = svc.Answer("nonsense", Answer{})
	assert.Equal(t, files.CodeInvalid, files.CodeOf(err))
}

func TestReleaseAbortsEverythingStillWaiting(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("ftp://host/")
	svc.trackOp(op)

	result := make(chan bool, 1)
	go func() {
		_, aborted, _, _, _, _, _, _ := op.AskPassword("Enter password", "", "", needPassword)
		result <- aborted
	}()

	<-bus.notify
	op.release(nil)
	assert.True(t, <-result)

	_, aborted, _, _, _, _, _, _ := op.AskPassword("Enter password", "", "", needPassword)
	assert.True(t, aborted, "a released operation answers without asking again")
}

func TestAskPasswordUsesAPasswordFromTheURIOnce(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("sftp://ana@host/")
	op.password = "s3cret"
	svc.trackOp(op)

	handled, aborted, password, user, domain, anonymous, save, _ := op.AskPassword("Enter password", "ana", "WORK", needPassword|savingAllowed)
	assert.True(t, handled)
	assert.False(t, aborted)
	assert.Equal(t, "s3cret", password)
	assert.Equal(t, "ana", user)
	assert.Equal(t, "WORK", domain)
	assert.False(t, anonymous)
	assert.Zero(t, save)
	assert.Empty(t, bus.notify)

	go func() { _, _, _, _, _, _, _, _ = op.AskPassword("Wrong password", "ana", "", needPassword) }()
	ask := <-bus.notify
	assert.Equal(t, "Wrong password", ask.Message)
	assert.Equal(t, "sftp://ana@host/", ask.URI)
	require.NoError(t, svc.Answer(ask.ID, Answer{Abort: true}))
}

func TestAskPasswordAsksWhenTheURIHadNoUser(t *testing.T) {
	svc, bus := opService(t)
	op := svc.newOp("sftp://host/")
	op.password = "s3cret"
	svc.trackOp(op)

	go func() { _, _, _, _, _, _, _, _ = op.AskPassword("Enter password", "", "", needPassword|needUsername) }()
	ask := <-bus.notify
	assert.True(t, ask.NeedUsername)
	require.NoError(t, svc.Answer(ask.ID, Answer{Abort: true}))
}

func TestAnAbortedQuestionIsAnsweredWithNo(t *testing.T) {
	for _, unattended := range []bool{true, false} {
		svc, bus := opService(t)
		op := svc.newOp("davs://host/")
		op.unattended = unattended
		svc.trackOp(op)

		var aborted bool
		var choice uint32
		done := make(chan struct{})
		go func() {
			_, aborted, choice, _ = op.AskQuestion("Identity Verification Failed", []string{"Yes", "No"})
			close(done)
		}()
		if !unattended {
			require.NoError(t, svc.Answer((<-bus.notify).ID, Answer{Abort: true}))
		}
		select {
		case <-done:
		case <-time.After(time.Second):
			op.release(nil)
			t.Fatal("an unattended operation waited for an answer")
		}
		assert.True(t, aborted, "unattended: %v", unattended)
		assert.Equal(t, uint32(1), choice, "unattended: %v", unattended)
		assert.Equal(t, unattended, len(bus.asks) == 0)
	}
}

func TestAskPasswordSavesPermanentlyForAutoconnect(t *testing.T) {
	off := false
	cases := []struct {
		name   string
		flags  uint32
		answer Answer
		saved  bool
		can    bool
		save   uint32
		choice bool
	}{
		{"left on", needPassword | savingAllowed, Answer{Password: "x"}, false, true, 2, true},
		{"switched off", needPassword | savingAllowed, Answer{Password: "x", Save: 1, Autoconnect: &off}, true, true, 1, false},
		{"anonymous", needPassword | savingAllowed, Answer{Anonymous: true}, false, true, 0, false},
		{"anonymous, saved before", needPassword | savingAllowed, Answer{Anonymous: true}, true, true, 0, true},
		{"saving not allowed", needPassword, Answer{Password: "x"}, false, false, 0, false},
		{"saving not allowed, saved before", needPassword, Answer{Password: "x", Autoconnect: &off}, true, false, 0, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			svc, bus := opService(t)
			op := svc.newOp("smb://host/share")
			op.canAutoconnect = true
			op.autoconnect = true
			op.autoconnectSaved = tc.saved
			svc.trackOp(op)

			save := make(chan uint32, 1)
			go func() {
				_, _, _, _, _, _, saved, _ := op.AskPassword("Enter password", "ana", "", tc.flags)
				save <- saved
			}()

			ask := <-bus.notify
			assert.Equal(t, tc.can, ask.CanAutoconnect)
			assert.Equal(t, tc.can || tc.saved, ask.Autoconnect)

			require.NoError(t, svc.Answer(ask.ID, tc.answer))
			assert.Equal(t, tc.save, <-save)
			assert.Equal(t, tc.choice, op.autoconnectChoice())
		})
	}
}

func TestAskPasswordSavesAURIPasswordForAutoconnect(t *testing.T) {
	svc, _ := opService(t)
	op := svc.newOp("sftp://ana@host/")
	op.password = "s3cret"
	op.autoconnect = true
	svc.trackOp(op)

	_, _, _, _, _, _, save, _ := op.AskPassword("Enter password", "ana", "", needPassword|savingAllowed)
	assert.Equal(t, uint32(2), save)
	assert.True(t, op.autoconnectChoice())

	op.password = "s3cret"
	_, _, _, _, _, _, save, _ = op.AskPassword("Enter password", "ana", "", needPassword)
	assert.Zero(t, save)
	assert.False(t, op.autoconnectChoice(), "nothing was saved for the next connect")
}
