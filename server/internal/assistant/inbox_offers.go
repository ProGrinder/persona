package assistant

import (
	"cmp"
	"context"
	"net/url"
	"slices"
	"strings"

	"github.com/nwverse/persona/server/internal/assistant/inboxoffer/inboxofferadapt"
	"github.com/nwverse/persona/server/internal/assistant/relaypriority"
	"github.com/nwverse/persona/server/internal/assistantwire"
	"github.com/nwverse/persona/server/internal/i18n"
	"github.com/nwverse/persona/server/internal/proto"
)

// What an Inbox item offers the user now, decided here once for every client (#19151, docs/assistant/inbox.md "Item
// actions"; the rules are internal/assistant/inboxoffer's): can_reply and can_draft on every listed item, actions on its
// suggestion, and on the item's own page the hand-off presets and targets. The list's kept bytes depend on the item
// alone (inbox_list_memo.go), so the item's offers read only the item: the live reply policy, the visibility settings
// and the hub's module flags are still applied when the user acts (POST …/draft re-checks the policy; a client hides a
// mail's reply while the hub's mail module is off, as for every mail surface).

// itemOffers are what listed() writes as the item's can_reply and can_draft.
func itemOffers(it *InboxItem) assistantwire.InboxItemOffers {
	var r inboxofferadapt.Reply
	// The order the reply route tries (replyInboxDoFull): a connector's thread, the extension that took Lark over, mail.
	switch {
	case it.Connector != nil:
		r.Connector(it.Connector.CanReply)
	case migratedThread(it) != "":
		r.Thread()
	case it.Mail != nil:
		r.Mail()
	}
	if it.DoneAt != nil {
		r.Done()
	}
	if g := currentSuggestion(it); g != nil {
		r.Suggestion(g.Kind, g.Handback)
	}
	if it.VisibilityExcluded {
		r.Quarantined()
	}
	if route := listedReplyRoute(it); route != "" {
		r.Policy(route)
	}
	return r.Offers()
}

// listedReplyRoute is the reply policy's route for exactly what the item holds now: the compiled snapshot's, else the
// legacy classification's, and "" when neither was made for its current content (new messages since, or never
// classified: the draft route classifies it then).
func listedReplyRoute(it *InboxItem) string {
	if snap := it.ReplyPolicy; snap != nil && snap.Route != "" {
		if snap.ContentVersion == replyPolicyContentVersion(it) {
			return snap.Route
		}
		return ""
	}
	if it.ReplyMode != "" && it.ReplyClassifiedOf == replyPolicyContentVersion(it) {
		return it.ReplyMode
	}
	return ""
}

// suggestionOffers are what listed() writes as the suggestion's actions.
func suggestionOffers(g *InboxSuggestion) assistantwire.InboxSuggestionOffers {
	if g.TargetStale {
		return assistantwire.InboxSuggestionOffers{Actions: []assistantwire.InboxSuggestionAction{assistantwire.InboxSuggestionActionReject}}
	}
	return inboxofferadapt.Suggestion(g.Kind, g.Handback)
}

// Only the owner's opt-in detail carries explanations, separate from sendable targets.
type inboxUnavailableChat struct {
	MachineID string `json:"machine_id"`
	SessionID string `json:"session_id"`
	Title     string `json:"title"`
	Reason    string `json:"reason"`
}

// inboxHandoffOffers are GET /api/v1/inbox/{id}'s handoff for the user's own devices, using only this manager's devices
// and settings. The live Agent and Persona conversation lists are ranked independently.
func (s *Service) inboxHandoffOffers(ctx context.Context, item *InboxItem, lang i18n.Lang, query url.Values) (*assistantwire.InboxHandoffOffers, []inboxUnavailableChat) {
	var exclude *SessionRef
	if item.Agent != nil {
		exclude = &SessionRef{MachineID: item.Agent.MachineID, SessionID: item.Agent.SessionID}
	}
	all := query.Get("handoff_conversations") == "all"
	h, unavailable := s.collectHandoffTargets(ctx, s.settings(ctx), exclude, all && query.Get("handoff_resume") == "1")
	out := h.Offers(string(lang), all)
	return &out, unavailable
}

func (s *Service) handoffTargets(ctx context.Context, cfg Settings, exclude *SessionRef) inboxofferadapt.Handoff {
	h, _ := s.collectHandoffTargets(ctx, cfg, exclude, false)
	return h
}

func (s *Service) collectHandoffTargets(ctx context.Context, cfg Settings, exclude *SessionRef, picker bool) (inboxofferadapt.Handoff, []inboxUnavailableChat) {
	var unavailable []inboxUnavailableChat
	var h inboxofferadapt.Handoff
	if picker {
		h.AllowResumableConversations()
	}
	if s.devs != nil {
		archived, archiveKnown := s.archivedSet()
		for _, d := range s.devs.List() {
			if !d.Online {
				continue
			}
			background := s.backgroundMatcher(ctx, d.ID)
			sessions := s.deletionRows(ctx, d.ID, s.decorated(d.ID), false)
			sessions = slices.DeleteFunc(sessions, func(row proto.Session) bool {
				if !row.Assistant {
					return picker && (!inboxReadable(row) || s.hiddenByDirectory(d.ID, row) || inboxStopped(row) || row.ReadOnlyReason != "")
				}
				_, isArchived := archived[row.SessionID]
				processing := exclude != nil && exclude.SessionID == row.SessionID && s.sameMachine(exclude.MachineID, d.ID)
				if !d.Reachable || !archiveKnown || processing ||
					row.SessionID == cfg.Main || row.SessionID == cfg.BackgroundSupervisor || background.matches(&row) ||
					spaceOf(row) != "" || s.isInboxModelCall(ctx, d.ID, row.SessionID, row.Origin) {
					return true
				}
				if !picker {
					return isArchived || s.isGuest(ctx, d.ID, row.SessionID)
				}
				send, reason := s.inboxConversationStatus(ctx, row, isArchived)
				if reason != "" {
					unavailable = append(unavailable, inboxUnavailableChat{d.ID, row.SessionID, strings.TrimSpace(row.Title), reason})
				}
				return !send
			})
			h.Computer(cmp.Or(d.Name, d.ID), d.Online, sessions)
		}
	}
	return h, unavailable
}

// The normal fleet view may clear a legacy terminal's read-only flags or suppress an
// offline turn error. Check the node's own row too, without changing that view.
func (s *Service) inboxConversationStatus(ctx context.Context, row proto.Session, filed bool) (send bool, reason string) {
	if !row.Assistant || !inboxReadable(row) || isMeetingRoomCwd(row.Cwd) {
		return false, ""
	}
	switch row.Origin {
	case OriginAside, OriginMeeting, OriginSubagent, OriginWeeklyReview, OriginInbox:
		return false, ""
	}
	if _, guest, err := s.guestOf(ctx, row.MachineID, row.SessionID); err != nil || guest {
		return false, ""
	}
	raw := row
	if s.devs != nil {
		var listed bool
		raw, listed = s.nodeSession(row.MachineID, row.SessionID)
		if !listed || !inboxReadable(raw) {
			return false, ""
		}
	}
	if filed || row.Archived || raw.Archived {
		return false, "archived"
	}
	if inboxStopped(row) || inboxStopped(raw) {
		return false, "stopped"
	}
	if row.ReadOnlyReason != "" || raw.ReadOnlyReason != "" || !relaypriority.A2ACanSendCapability(row) || !relaypriority.A2ACanSendCapability(raw) {
		return false, "read_only"
	}
	if row.Status == proto.StatusOffline || row.State == proto.StateOffline {
		return row.Cwd != "" && row.PaneID == "" && relaypriority.A2AAssistantWakeAllowed(row, true), ""
	}
	return true, ""
}

// Nodes predating capabilities list ordinary sessions without a source kind.
// A send capability alone never grants permission to reveal a title.
func inboxReadable(row proto.Session) bool {
	if row.SessionID == "" || row.LogicalPlaceholder || row.IsAgentIntroduced() || row.IsSubagent || row.IsDeleted() || row.HiddenByDirectory() {
		return false
	}
	if row.Capabilities == nil {
		return row.SourceKind == ""
	}
	return row.Capabilities.Read
}

func inboxStopped(row proto.Session) bool {
	// The legacy node sends a fixed read_only_reason for stopped terminals (node/stopped.go).
	return row.TurnErrorKind == proto.TurnErrorStopped || relaypriority.A2AStopped(row) ||
		row.ReadOnlyReason == "stopped" || row.ReadOnlyReason == proto.CodeAgentStopped ||
		strings.HasPrefix(row.ReadOnlyReason, "Agent 已停止：") // i18n-ignore
}
