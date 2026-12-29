"""The colors of the people, the same on every device."""

PALETTE = [{'name': name, 'color': color} for name, color in (
    ('Lime', '#DCFF31'), ('Mint', '#38EF97'), ('Blue', '#50A5FF'), ('Violet', '#9878FF'),
    ('Pink', '#FE8498'), ('Orange', '#FFA416'), ('Red', '#FF4D49'), ('Gold', '#FFD449'))]
FREE = ('Blue', 'Violet', 'Orange', 'Mint', 'Pink', 'Lime', 'Gold', 'Red')      # somebody new gets the first free one
NEAR = 20                                                                       # closer than this in RGB is one color to the eye


def _rgb(color):
    return [int(color[at:at + 2], 16) for at in (1, 3, 5)]


def _near(one, other):
    return sum((a - b) ** 2 for a, b in zip(_rgb(one), _rgb(other))) <= NEAR ** 2


def free(taken):
    """The first color nobody near these has. With all of them taken they begin again."""
    colors = {row['name']: row['color'] for row in PALETTE}
    return next((colors[name] for name in FREE if not any(_near(colors[name], other) for other in taken)),
                colors[FREE[len(taken) % len(FREE)]])
