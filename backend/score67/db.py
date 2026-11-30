import os
import time
from pathlib import Path

from sqlalchemy import false, JSON, LargeBinary, Boolean, Float, ForeignKey, Integer, String, Text, create_engine, event, text
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column, sessionmaker


class Base(DeclarativeBase):
    pass


class Board(Base):
    __tablename__ = "scoreboard"
    slug: Mapped[str] = mapped_column(String(10), primary_key=True)
    name: Mapped[str] = mapped_column(String(80))
    language: Mapped[str] = mapped_column(String(2))
    pin_hash: Mapped[str] = mapped_column(String(200))
    failed_count: Mapped[int] = mapped_column(default=0)
    locked_until: Mapped[float] = mapped_column(Float, default=0)
    active_match: Mapped[str | None] = mapped_column(String(36), nullable=True)
    created_at: Mapped[float] = mapped_column(Float)
    location: Mapped[dict | None] = mapped_column(JSON, nullable=True)
    description: Mapped[str | None] = mapped_column(String(300), nullable=True)
    stream_url: Mapped[str | None] = mapped_column(String(300), nullable=True)
    # Private boards hide spectator views; the overlay key keeps OBS working.
    private: Mapped[bool] = mapped_column(Boolean, default=False, server_default=false())
    overlay_key: Mapped[str | None] = mapped_column(String(32), nullable=True)
    # Optional email login: the owner gets control on any device after signing in.
    owner_id: Mapped[str | None] = mapped_column(ForeignKey("account.id"), nullable=True, index=True)
    # Optional nickname given at creation, shown to viewers ("created by …").
    creator: Mapped[str | None] = mapped_column(String(40), nullable=True)


class Account(Base):
    """An email address that signed in once; there are no passwords."""
    __tablename__ = "account"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    email: Mapped[str] = mapped_column(String(254), unique=True)
    language: Mapped[str] = mapped_column(String(2))
    created_at: Mapped[float] = mapped_column(Float)


class AccountSession(Base):
    """A signed-in browser (cookie score67_account); only the token hash is stored."""
    __tablename__ = "account_session"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    account_id: Mapped[str] = mapped_column(ForeignKey("account.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[float] = mapped_column(Float)
    last_seen_at: Mapped[float] = mapped_column(Float)


class LoginToken(Base):
    """Single-use sign-in link sent by email, valid for 30 minutes."""
    __tablename__ = "login_token"
    token_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    email: Mapped[str] = mapped_column(String(254), index=True)
    created_at: Mapped[float] = mapped_column(Float)
    expires_at: Mapped[float] = mapped_column(Float)
    used_at: Mapped[float | None] = mapped_column(Float, nullable=True)


class Asset(Base):
    """Uploaded team logo, always re-encoded server-side (PNG, max 256 px)."""
    __tablename__ = "asset"
    id: Mapped[str] = mapped_column(String(32), primary_key=True)
    slug: Mapped[str] = mapped_column(ForeignKey("scoreboard.slug"), index=True)
    content_type: Mapped[str] = mapped_column(String(30))
    data: Mapped[bytes] = mapped_column(LargeBinary)
    created_at: Mapped[float] = mapped_column(Float)


class Display(Base):
    """A physical scoreboard driver (e.g. Raspberry Pi) that shows one board."""
    __tablename__ = "display"
    id: Mapped[str] = mapped_column(String(12), primary_key=True)
    name: Mapped[str] = mapped_column(String(60))
    token_hash: Mapped[str | None] = mapped_column(String(64), nullable=True, unique=True)
    pairing_code: Mapped[str | None] = mapped_column(String(6), nullable=True, unique=True)
    pairing_expires_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    board_slug: Mapped[str | None] = mapped_column(ForeignKey("scoreboard.slug"), nullable=True)
    created_at: Mapped[float] = mapped_column(Float)
    paired_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    last_seen_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    # Self-registering devices (ESP32 firmware): the hash of a key the device
    # generated once; the device shows pairing_code on its panel until claimed.
    device_key_hash: Mapped[str | None] = mapped_column(String(64), nullable=True, unique=True)
    brightness: Mapped[int | None] = mapped_column(Integer, nullable=True)
    identify_until: Mapped[float | None] = mapped_column(Float, nullable=True)
    fw_version: Mapped[str | None] = mapped_column(String(20), nullable=True)
    rssi: Mapped[int | None] = mapped_column(Integer, nullable=True)
    # OTA: "test" panels also get beta releases; the last update status the device reported.
    fw_channel: Mapped[str | None] = mapped_column(String(10), nullable=True)
    ota_status: Mapped[str | None] = mapped_column(String(60), nullable=True)
    # Switches to whatever game its owner opens in the control center.
    follow: Mapped[bool] = mapped_column(Boolean, default=True, server_default="1")


class FirmwareRelease(Base):
    """An LED panel firmware build for over-the-air updates (stored like logos, in the database).
    channel: "test" (beta panels only), "stable" (everyone) or "off" (withdrawn)."""
    __tablename__ = "firmware_release"
    version: Mapped[str] = mapped_column(String(20), primary_key=True)
    data: Mapped[bytes] = mapped_column(LargeBinary, deferred=True)
    sha256: Mapped[str] = mapped_column(String(64))
    size: Mapped[int] = mapped_column(Integer)
    channel: Mapped[str] = mapped_column(String(10))
    notes: Mapped[str | None] = mapped_column(String(300), nullable=True)
    created_at: Mapped[float] = mapped_column(Float)


class DisplayAdmin(Base):
    """A browser allowed to manage a display (cookie score67d_<display id>)."""
    __tablename__ = "display_admin"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    display_id: Mapped[str] = mapped_column(ForeignKey("display.id", ondelete="CASCADE"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    created_at: Mapped[float] = mapped_column(Float)


class Device(Base):
    """A browser, or several browsers joined through a connect link. Its boards are
    the admin entries pointing at it ("Meine Scoreboards" without email login)."""
    __tablename__ = "device"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    # Hash of the current connect link code; a new link replaces the old one.
    link_hash: Mapped[str | None] = mapped_column(String(64), nullable=True, unique=True)
    created_at: Mapped[float] = mapped_column(Float)


class SavedTeam(Base):
    """A team kept for later games; belongs to a browser and, if signed in, an account."""
    __tablename__ = "saved_team"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    device_id: Mapped[str | None] = mapped_column(ForeignKey("device.id", ondelete="SET NULL"), nullable=True, index=True)
    account_id: Mapped[str | None] = mapped_column(ForeignKey("account.id", ondelete="CASCADE"), nullable=True, index=True)
    sport: Mapped[str] = mapped_column(String(12))
    name: Mapped[str] = mapped_column(String(60))
    short: Mapped[str] = mapped_column(String(8))
    color: Mapped[str] = mapped_column(String(7))
    players: Mapped[list] = mapped_column(JSON)
    updated_at: Mapped[float] = mapped_column(Float)


class Tournament(Base):
    """A tournament on one scoreboard (score67/tournament.py): its games are the
    board's matches. teams: [{id, name, short, color, saved_team_id, players}];
    games: [{match_id, home, away, result}] in play order (home/away = team ids,
    result = {home, away} entered by hand or None); settings: periods, minutes,
    break_minutes, points {win, draw, loss}, tz (minutes east of UTC)."""
    __tablename__ = "tournament"
    slug: Mapped[str] = mapped_column(ForeignKey("scoreboard.slug"), primary_key=True)
    name: Mapped[str] = mapped_column(String(80))
    sport: Mapped[str] = mapped_column(String(12))
    starts_at: Mapped[float] = mapped_column(Float)
    settings: Mapped[dict] = mapped_column(JSON)
    teams: Mapped[list] = mapped_column(JSON)
    games: Mapped[list] = mapped_column(JSON)
    created_at: Mapped[float] = mapped_column(Float)
    updated_at: Mapped[float] = mapped_column(Float)


class DeviceToken(Base):
    """One per browser (cookie score67_device); only the hash is stored."""
    __tablename__ = "device_token"
    token_hash: Mapped[str] = mapped_column(String(64), primary_key=True)
    device_id: Mapped[str] = mapped_column(ForeignKey("device.id", ondelete="CASCADE"), index=True)
    created_at: Mapped[float] = mapped_column(Float)
    last_seen_at: Mapped[float] = mapped_column(Float)


class Admin(Base):
    __tablename__ = "scoreboard_admin"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    slug: Mapped[str] = mapped_column(ForeignKey("scoreboard.slug"), index=True)
    token_hash: Mapped[str] = mapped_column(String(64), unique=True)
    label: Mapped[str] = mapped_column(String(60))
    last_seen_at: Mapped[float] = mapped_column(Float)
    revoked: Mapped[bool] = mapped_column(Boolean, default=False)
    # Set for the admin entry an owner gets through email login (no device cookie).
    account_id: Mapped[str | None] = mapped_column(ForeignKey("account.id"), nullable=True, index=True)
    # The browser (or group of connected browsers) this entry belongs to.
    device_id: Mapped[str | None] = mapped_column(ForeignKey("device.id"), nullable=True, index=True)


class Match(Base):
    __tablename__ = "match"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    slug: Mapped[str] = mapped_column(ForeignKey("scoreboard.slug"), index=True)
    revision: Mapped[int] = mapped_column(Integer, default=0)
    state: Mapped[dict] = mapped_column(JSON)
    created_at: Mapped[float] = mapped_column(Float, default=time.time)
    scheduled_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    archived_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    deleted_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    trashed_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    trash_reason: Mapped[str | None] = mapped_column(String(20), nullable=True)
    # Last management activity (restore, schedule, activate); events carry their own times.
    touched_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    # Facts taken from a league website (fixtures.stored): link, game number, league, venue, clubs.
    fixture: Mapped[dict | None] = mapped_column(JSON, nullable=True)


class MatchEvent(Base):
    __tablename__ = "match_event"
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    match_id: Mapped[str] = mapped_column(ForeignKey("match.id"), index=True)
    admin_id: Mapped[str] = mapped_column(ForeignKey("scoreboard_admin.id"))
    payload: Mapped[dict] = mapped_column(JSON)
    before: Mapped[dict] = mapped_column(JSON)
    cancelled: Mapped[bool] = mapped_column(Boolean, default=False)


class Receipt(Base):
    __tablename__ = "command_receipt"
    id: Mapped[str] = mapped_column(String(100), primary_key=True)
    fingerprint: Mapped[str] = mapped_column(String(64))


class ForumPost(Base):
    """A forum thread (thread_id None) or a reply. Unpublished until the
    author's email is confirmed with a code; the address is never shown."""
    __tablename__ = "forum_post"
    id: Mapped[int] = mapped_column(Integer, primary_key=True, autoincrement=True)
    thread_id: Mapped[int | None] = mapped_column(ForeignKey("forum_post.id"), nullable=True, index=True)
    title: Mapped[str | None] = mapped_column(String(120), nullable=True)
    body: Mapped[str] = mapped_column(Text)
    author_name: Mapped[str] = mapped_column(String(60))
    email: Mapped[str] = mapped_column(String(254))
    account_id: Mapped[str | None] = mapped_column(ForeignKey("account.id"), nullable=True)
    language: Mapped[str] = mapped_column(String(2), default="de")
    created_at: Mapped[float] = mapped_column(Float)
    code_hash: Mapped[str | None] = mapped_column(String(64), nullable=True)
    code_expires_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    code_attempts: Mapped[int] = mapped_column(Integer, default=0)
    published_at: Mapped[float | None] = mapped_column(Float, nullable=True, index=True)
    hidden_at: Mapped[float | None] = mapped_column(Float, nullable=True)
    # One-click hide link in the moderator notification.
    moderation_hash: Mapped[str | None] = mapped_column(String(64), nullable=True)


class RateLimit(Base):
    __tablename__ = "rate_limit"
    key: Mapped[str] = mapped_column(String(100), primary_key=True)
    count: Mapped[int] = mapped_column(Integer)
    reset_at: Mapped[float] = mapped_column(Float)


def database(url: str | None = None):
    url = url or os.getenv("DATABASE_URL", "sqlite:///./data/score67.db")
    if url.startswith("sqlite"):
        Path("data").mkdir(exist_ok=True)
    engine = create_engine(url, connect_args={"check_same_thread": False} if url.startswith("sqlite") else {})
    if url.startswith("sqlite"):
        @event.listens_for(engine, "connect")
        def configure(connection, _):
            connection.execute("PRAGMA foreign_keys=ON")
            connection.execute("PRAGMA journal_mode=WAL")
    if os.getenv("AUTO_CREATE_SCHEMA", "true").lower() == "true":
        Base.metadata.create_all(engine)
    else:
        with engine.connect() as connection:
            version = connection.execute(text("SELECT version_num FROM alembic_version")).scalar_one()
            if version != "0021_tournament":
                raise RuntimeError("Database schema does not match this release; run migrations first")
    return engine, sessionmaker(engine, expire_on_commit=False)


class ChatMessage(Base):
    __tablename__ = "chat_message"
    id: Mapped[str] = mapped_column(String(36), primary_key=True)
    slug: Mapped[str] = mapped_column(ForeignKey("scoreboard.slug", ondelete="CASCADE"), index=True)
    name: Mapped[str] = mapped_column(String(40))
    text: Mapped[str] = mapped_column(String(500))
    controller: Mapped[bool] = mapped_column(Boolean)
    created_at: Mapped[float] = mapped_column(Float)
