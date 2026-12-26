package auth

import (
	"github.com/teri-farti/noct-Messenger/server/pkg/keyset"
	pb "github.com/teri-farti/noct-Messenger/server/pkg/proto"
)

func ValidateBundle(b *pb.PreKeyBundle) error { return keyset.ValidateBundle(b) }
