package service

import (
	"context"
	"errors"
	"fmt"
	"path/filepath"
	"strings"
	"time"

	"github.com/WhiteBr1ck/MyPlayerGO/internal/clouddrive"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/drives"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/i18n"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/store"
	"github.com/WhiteBr1ck/MyPlayerGO/internal/vfs"
)

/*
 * 网盘 on the phone and the television: no OpenList, the drives are opened in
 * the app (package clouddrive). A sign-in is told by the same event as on the
 * desktop; DriveSignIn.QR is what the code says, the app draws it. A code is
 * scanned by the drive's app on another device; on the phone itself the
 * drive's own page is opened instead.
 */

var hostDrives *clouddrive.Set

func (a *AppAPI) hostDrivesInit() {
	hostDrives = clouddrive.Open(filepath.Join(a.store.DataDir, "drives"))
	drives.Inside = hostDrives
	go func() {
		time.Sleep(20 * time.Second)
		if used, ok := a.usedDrives(); ok {
			hostDrives.Keep(used)
		}
	}()
}

// HostDriveSignIn begins signing in to a drive with a code: for the server
// given (its sign-in is replaced), or for a new one with serverID "". The
// drive's app reads the code; for a drive without such codes the user's phone
// does, and signs in on the drive's page there (HostDriveGive).
func (a *AppAPI) HostDriveSignIn(kind, serverID string) (DriveSignIn, error) {
	job, ctx, err := a.hostDriveJob(kind, serverID)
	if err != nil {
		return DriveSignIn{}, err
	}
	st := DriveSignIn{ID: job.id, Kind: kind, Phase: "loading"}
	go func() {
		defer job.end()
		var secret clouddrive.Secret
		var err error
		if clouddrive.HasCode(kind) {
			secret, err = clouddrive.SignInByCode(ctx, kind, func(c clouddrive.Code) {
				phase := "qr"
				if c.Scanned {
					phase = "scanned"
				}
				job.tell(DriveSignIn{Phase: phase, QR: c.Text})
			})
		} else {
			secret, err = hostDriveByPhone(ctx, job)
		}
		if err == nil {
			_, err = a.hostDriveOpen(ctx, job, serverID, secret)
		}
		job.over(ctx, err)
	}()
	return st, nil
}

// hostDriveByPhone waits for a sign-in made on the user's phone.
func hostDriveByPhone(ctx context.Context, job *driveJob) (clouddrive.Secret, error) {
	h, err := clouddrive.WaitForPhone(job.kind.ID, "Apple TV")
	if err != nil {
		return nil, err
	}
	job.tell(DriveSignIn{Phase: "qr", QR: h.Code})
	return h.Wait(ctx)
}

// HostDrivePage is the drive's own sign-in page for a phone. What it ends
// with is a ticket, for HostDriveTicket or HostDriveGive.
func (a *AppAPI) HostDrivePage(kind string) (clouddrive.Page, error) {
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	p, err := clouddrive.SignInPage(ctx, kind)
	if err != nil {
		return p, errors.New(driveErrorText(err))
	}
	return p, nil
}

// HostDriveCode reads the code of a television that waits for a sign-in.
func (a *AppAPI) HostDriveCode(code string) (clouddrive.Television, error) {
	t, err := clouddrive.ReadCode(code)
	if err != nil {
		return clouddrive.Television{}, err
	}
	return *t, nil
}

// HostDriveGive ends a sign-in on the drive's page for the television whose
// code was read. Nothing of it is kept here.
func (a *AppAPI) HostDriveGive(code, ticket string) error {
	t, err := clouddrive.ReadCode(code)
	if err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Minute)
	defer cancel()
	secret, err := clouddrive.SignInByTicket(ctx, t.Kind, ticket)
	if err == nil {
		err = t.Send(ctx, secret)
	}
	if err != nil {
		return errors.New(driveErrorText(err))
	}
	return nil
}

func (a *AppAPI) HostDriveTicket(kind, serverID, ticket string) (store.MountServer, error) {
	job, ctx, err := a.hostDriveJob(kind, serverID)
	if err != nil {
		return store.MountServer{}, err
	}
	defer job.end()
	secret, err := clouddrive.SignInByTicket(ctx, kind, ticket)
	if err != nil {
		return store.MountServer{}, errors.New(driveErrorText(err))
	}
	srv, err := a.hostDriveOpen(ctx, job, serverID, secret)
	if err != nil {
		return srv, errors.New(driveErrorText(err))
	}
	return srv, nil
}

// HostDriveCancel ends the sign-in id.
func (a *AppAPI) HostDriveCancel(id int64) { a.DriveSignInCancel(id) }

func (a *AppAPI) hostDriveJob(kind, serverID string) (*driveJob, context.Context, error) {
	k, ok := drives.KindByID(kind)
	if !ok { // the desktop has it under 更多网盘
		k = drives.Kind{ID: kind}
	}
	if !clouddrive.Known(kind) {
		return nil, nil, fmt.Errorf("unknown drive %q", kind)
	}
	host := drives.NewHost(kind)
	if serverID != "" {
		s, ok := a.serverByID(serverID)
		if host = strings.ToLower(vfs.EndpointOf(s).Host); !ok || drives.KindOf(host) != kind {
			return nil, nil, errors.New(i18n.T("svc.err.serverNotFound"))
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), driveSignInLimit)
	job := &driveJob{a: a, kind: k, host: host, cancel: cancel}
	driveJobs.Lock()
	driveJobs.last++
	job.id = driveJobs.last
	old := driveJobs.cur
	driveJobs.cur = job
	driveJobs.Unlock()
	if old != nil {
		old.cancel()
	}
	return job, ctx, nil
}

func (a *AppAPI) hostDriveOpen(ctx context.Context, j *driveJob, serverID string, secret clouddrive.Secret) (store.MountServer, error) {
	j.tell(DriveSignIn{Phase: "opening"})
	if err := hostDrives.SignIn(ctx, j.host, secret); err != nil {
		return store.MountServer{}, err
	}
	srv, err := a.saveDrive(j.host, j.kind.ID, i18n.T("drive.name."+j.kind.ID), serverID)
	if err != nil {
		return srv, err
	}
	_, _ = a.ListDirectory(srv.ID, "/") // its status
	if now, ok := a.serverByID(srv.ID); ok {
		srv = now
	}
	j.tell(DriveSignIn{Phase: "done", Server: &srv})
	return srv, nil
}

// over tells how a sign-in that didn't succeed ended.
func (j *driveJob) over(ctx context.Context, err error) {
	switch {
	case err == nil:
	case ctx.Err() != nil:
		j.tell(DriveSignIn{Phase: "cancelled"})
	default:
		j.tell(DriveSignIn{Phase: "error", Error: driveErrorText(err)})
	}
}

func (j *driveJob) end() {
	j.cancel()
	driveJobs.Lock()
	if driveJobs.cur == j {
		driveJobs.cur = nil
	}
	driveJobs.Unlock()
}
