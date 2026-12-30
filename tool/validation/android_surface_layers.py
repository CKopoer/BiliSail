"""Resolve independent video and Flutter buffers in the SurfaceFlinger tree."""
import re


def _nodes(layers):
    nodes = {}
    for line in layers.splitlines():
        match = re.match(r'(.+?#(\d+))\s+parentId=(\d+)', line.split('{', 1)[-1].strip())
        if match:
            name, layer_id, parent = match.groups()
            nodes[layer_id] = (name, parent)
    return nodes


def layered_surfaces(layers, composition):
    # Both siblings have the same activity in their names. Only Flutter's
    # SurfaceView receives the transparent UI buffers, even if created first.
    nodes = _nodes(layers)
    front, back = composition.get('foreground'), composition.get('underlay')
    if not front or not back or front == back:
        return None, None
    prefix = ' SurfaceView[dev.bilisail.bilisail.test/'
    hosts = {key for key, (name, _) in nodes.items()
             if name.startswith(back + prefix) and '](BLAST)' not in name}
    producers = {key for key, (name, parent) in nodes.items()
                 if parent in hosts and name.startswith('BiliSail codec video#')}
    video = [name for name, parent in nodes.values()
             if parent in producers and name.startswith('[BBQ] BiliSail codec video#')]
    flutter = [name for name, _ in nodes.values()
               if name.startswith(front + prefix) and '](BLAST)#' in name]
    if len(video) != 1 or len(flutter) != 1:
        return None, None
    return video[0], flutter[0]


def hcpp_foreground(layers):
    # Android can expose two ImpellerSurface siblings from the same engine.
    # Follow the overlay's descendants only. Its container and [BBQ] parent
    # carry no presentation history when Impeller submits to a child.
    nodes = _nodes(layers)
    roots = {key for key, (name, _) in nodes.items()
             if re.fullmatch(r'Flutter Overlay Surface#\d+', name)}
    bounds = {key for key, (name, _) in nodes.items()
              if name.startswith('Bounds for - dev.bilisail.bilisail.test/')}
    if bounds:
        roots = {key for key in roots if nodes[key][1] in bounds}
    queues = roots | {key for key, (name, parent) in nodes.items()
                      if parent in roots and name.startswith('[BBQ] Flutter Overlay Surface#')}
    overlays = [name for name, parent in nodes.values()
                if parent in queues and name.startswith('ImpellerSurface#')]
    return overlays[0] if len(overlays) == 1 else None
