"""Tournaments: one per scoreboard, its games are the board's matches."""
from alembic import op
import sqlalchemy as sa

revision = '0021_tournament'
down_revision = '0020_chat'
branch_labels = None
depends_on = None


def upgrade():
    op.create_table(
        'tournament',
        sa.Column('slug', sa.String(10), sa.ForeignKey('scoreboard.slug'), primary_key=True),
        sa.Column('name', sa.String(80), nullable=False),
        sa.Column('sport', sa.String(12), nullable=False),
        sa.Column('starts_at', sa.Float(), nullable=False),
        sa.Column('settings', sa.JSON(), nullable=False),
        sa.Column('teams', sa.JSON(), nullable=False),
        sa.Column('games', sa.JSON(), nullable=False),
        sa.Column('created_at', sa.Float(), nullable=False),
        sa.Column('updated_at', sa.Float(), nullable=False),
    )


def downgrade():
    op.drop_table('tournament')
