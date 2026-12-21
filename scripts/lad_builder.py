"""Reusable TIA Portal V18+ LAD (FlgNet/v4) XML builder for Openness import."""

import xml.etree.ElementTree as ET
import xml.sax.saxutils as sax


def esc(s: str) -> str:
    return sax.escape(str(s), {'"': '&quot;'})


class NetworkBuilder:
    def __init__(self, title: str, culture: str = "en-US", flgnet_version: str = "v4", comment: str = ""):
        self.title = title
        self.comment = comment
        self.culture = culture
        self.flgnet_version = flgnet_version
        self.uid = 20
        self.parts = []
        self.wires = []
        self.power_targets = []

    def next_uid(self) -> int:
        self.uid += 1
        return self.uid

    def add_wire(self, *endpoints):
        wuid = self.next_uid()
        lines = [f'    <Wire UId="{wuid}">']
        for ep in endpoints:
            lines.append(f'      {ep}')
        lines.append('    </Wire>')
        self.wires.append("\n".join(lines))
        return wuid

    def ident_global(self, *components) -> int:
        u = self.next_uid()
        comps = "\n".join(f'        <Component Name="{esc(c)}" />' for c in components)
        self.parts.append(
            f'    <Access Scope="GlobalVariable" UId="{u}">\n'
            f'      <Symbol>\n{comps}\n      </Symbol>\n'
            f'    </Access>'
        )
        return u

    def ident_local(self, name: str) -> int:
        u = self.next_uid()
        self.parts.append(
            f'    <Access Scope="LocalVariable" UId="{u}">\n'
            f'      <Symbol>\n        <Component Name="{esc(name)}" />\n      </Symbol>\n'
            f'    </Access>'
        )
        return u

    def ident_const(self, ctype: str, val: str) -> int:
        u = self.next_uid()
        if ctype == "Time":
            self.parts.append(
                f'    <Access Scope="TypedConstant" UId="{u}">\n'
                f'      <Constant>\n        <ConstantValue>{esc(val)}</ConstantValue>\n      </Constant>\n'
                f'    </Access>'
            )
        else:
            self.parts.append(
                f'    <Access Scope="LiteralConstant" UId="{u}">\n'
                f'      <Constant>\n'
                f'        <ConstantType>{esc(ctype)}</ConstantType>\n'
                f'        <ConstantValue>{esc(val)}</ConstantValue>\n'
                f'      </Constant>\n'
                f'    </Access>'
            )
        return u

    def _connect_src(self, src, dst_uid: int, dst_pin: str):
        if src == "PWR":
            self.power_targets.append((dst_uid, dst_pin))
        else:
            suid, spin = src
            self.add_wire(
                f'<NameCon UId="{suid}" Name="{spin}" />',
                f'<NameCon UId="{dst_uid}" Name="{dst_pin}" />'
            )

    def contact(self, src, var_uid: int, negated: bool = False):
        u = self.next_uid()
        if negated:
            self.parts.append(f'    <Part Name="Contact" UId="{u}">\n      <Negated Name="operand" />\n    </Part>')
        else:
            self.parts.append(f'    <Part Name="Contact" UId="{u}" />')
        self._connect_src(src, u, "in")
        self.add_wire(f'<IdentCon UId="{var_uid}" />', f'<NameCon UId="{u}" Name="operand" />')
        return (u, "out")

    def cmp(self, op: str, srctype: str, src, in1_uid: int, in2_uid: int):
        u = self.next_uid()
        self.parts.append(
            f'    <Part Name="{op}" UId="{u}">\n'
            f'      <TemplateValue Name="SrcType" Type="Type">{srctype}</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "pre")
        self.add_wire(f'<IdentCon UId="{in1_uid}" />', f'<NameCon UId="{u}" Name="in1" />')
        self.add_wire(f'<IdentCon UId="{in2_uid}" />', f'<NameCon UId="{u}" Name="in2" />')
        return (u, "out")

    def or_gate(self, *srcs):
        u = self.next_uid()
        self.parts.append(
            f'    <Part Name="O" UId="{u}">\n'
            f'      <TemplateValue Name="Card" Type="Cardinality">{len(srcs)}</TemplateValue>\n'
            f'    </Part>'
        )
        for idx, s in enumerate(srcs, start=1):
            self._connect_src(s, u, f"in{idx}")
        return (u, "out")

    def coil(self, kind: str, src, var_uid: int):
        u = self.next_uid()
        self.parts.append(f'    <Part Name="{kind}" UId="{u}" />')
        self._connect_src(src, u, "in")
        self.add_wire(f'<IdentCon UId="{var_uid}" />', f'<NameCon UId="{u}" Name="operand" />')
        return (u, "out")

    def move(self, src, in_uid: int, out_uid: int, disable_eno: bool = True):
        u = self.next_uid()
        attr = ' DisabledENO="true"' if disable_eno else ''
        self.parts.append(
            f'    <Part Name="Move" UId="{u}"{attr}>\n'
            f'      <TemplateValue Name="Card" Type="Cardinality">1</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "en")
        self.add_wire(f'<IdentCon UId="{in_uid}" />', f'<NameCon UId="{u}" Name="in" />')
        self.add_wire(f'<NameCon UId="{u}" Name="out1" />', f'<IdentCon UId="{out_uid}" />')
        return (u, "eno")

    def add(self, srctype: str, src, in1_uid: int, in2_uid: int, out_uid: int, disable_eno: bool = True):
        u = self.next_uid()
        attr = ' DisabledENO="true"' if disable_eno else ''
        self.parts.append(
            f'    <Part Name="Add" UId="{u}"{attr}>\n'
            f'      <TemplateValue Name="Card" Type="Cardinality">2</TemplateValue>\n'
            f'      <TemplateValue Name="SrcType" Type="Type">{srctype}</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "en")
        self.add_wire(f'<IdentCon UId="{in1_uid}" />', f'<NameCon UId="{u}" Name="in1" />')
        self.add_wire(f'<IdentCon UId="{in2_uid}" />', f'<NameCon UId="{u}" Name="in2" />')
        self.add_wire(f'<NameCon UId="{u}" Name="out" />', f'<IdentCon UId="{out_uid}" />')
        return (u, "eno")

    def sub(self, srctype: str, src, in1_uid: int, in2_uid: int, out_uid: int, disable_eno: bool = True):
        u = self.next_uid()
        attr = ' DisabledENO="true"' if disable_eno else ''
        self.parts.append(
            f'    <Part Name="Sub" UId="{u}"{attr}>\n'
            f'      <TemplateValue Name="SrcType" Type="Type">{srctype}</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "en")
        self.add_wire(f'<IdentCon UId="{in1_uid}" />', f'<NameCon UId="{u}" Name="in1" />')
        self.add_wire(f'<IdentCon UId="{in2_uid}" />', f'<NameCon UId="{u}" Name="in2" />')
        self.add_wire(f'<NameCon UId="{u}" Name="out" />', f'<IdentCon UId="{out_uid}" />')
        return (u, "eno")

    def mul(self, srctype: str, src, in1_uid: int, in2_uid: int, out_uid: int, disable_eno: bool = True):
        u = self.next_uid()
        attr = ' DisabledENO="true"' if disable_eno else ''
        self.parts.append(
            f'    <Part Name="Mul" UId="{u}"{attr}>\n'
            f'      <TemplateValue Name="Card" Type="Cardinality">2</TemplateValue>\n'
            f'      <TemplateValue Name="SrcType" Type="Type">{srctype}</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "en")
        self.add_wire(f'<IdentCon UId="{in1_uid}" />', f'<NameCon UId="{u}" Name="in1" />')
        self.add_wire(f'<IdentCon UId="{in2_uid}" />', f'<NameCon UId="{u}" Name="in2" />')
        self.add_wire(f'<NameCon UId="{u}" Name="out" />', f'<IdentCon UId="{out_uid}" />')
        return (u, "eno")

    def div(self, srctype: str, src, in1_uid: int, in2_uid: int, out_uid: int, disable_eno: bool = True):
        u = self.next_uid()
        attr = ' DisabledENO="true"' if disable_eno else ''
        self.parts.append(
            f'    <Part Name="Div" UId="{u}"{attr}>\n'
            f'      <TemplateValue Name="SrcType" Type="Type">{srctype}</TemplateValue>\n'
            f'    </Part>'
        )
        self._connect_src(src, u, "en")
        self.add_wire(f'<IdentCon UId="{in1_uid}" />', f'<NameCon UId="{u}" Name="in1" />')
        self.add_wire(f'<IdentCon UId="{in2_uid}" />', f'<NameCon UId="{u}" Name="in2" />')
        self.add_wire(f'<NameCon UId="{u}" Name="out" />', f'<IdentCon UId="{out_uid}" />')
        return (u, "eno")

    def sr(self, s_src, r1_src, operand_uid: int):
        u = self.next_uid()
        self.parts.append(f'    <Part Name="Sr" UId="{u}" />')
        self._connect_src(s_src, u, "s")
        self._connect_src(r1_src, u, "r1")
        self.add_wire(f'<IdentCon UId="{operand_uid}" />', f'<NameCon UId="{u}" Name="operand" />')
        return (u, "q")

    def rs(self, r_src, s1_src, operand_uid: int):
        u = self.next_uid()
        self.parts.append(f'    <Part Name="Rs" UId="{u}" />')
        self._connect_src(r_src, u, "r")
        self._connect_src(s1_src, u, "s1")
        self.add_wire(f'<IdentCon UId="{operand_uid}" />', f'<NameCon UId="{u}" Name="operand" />')
        return (u, "q")

    def _timer(self, timer_name: str, db_name: str, member_name, src, pt_str: str, instance_scope: str = "GlobalVariable"):
        u = self.next_uid()
        inst_uid = self.next_uid()
        if member_name is None or instance_scope == "LocalVariable":
            comps = f'        <Component Name="{esc(member_name or db_name)}" />'
            scope = "LocalVariable"
        else:
            comps = (
                f'        <Component Name="{esc(db_name)}" />\n'
                f'        <Component Name="{esc(member_name)}" />'
            )
            scope = instance_scope
        self.parts.append(
            f'    <Part Name="{timer_name}" Version="1.0" UId="{u}">\n'
            f'      <Instance Scope="{esc(scope)}" UId="{inst_uid}">\n'
            f'{comps}\n'
            f'      </Instance>\n'
            f'      <TemplateValue Name="time_type" Type="Type">Time</TemplateValue>\n'
            f'    </Part>'
        )
        pt_uid = self.ident_const("Time", pt_str)
        open_et = self.next_uid()
        self._connect_src(src, u, "IN")
        self.add_wire(f'<IdentCon UId="{pt_uid}" />', f'<NameCon UId="{u}" Name="PT" />')
        self.add_wire(f'<NameCon UId="{u}" Name="ET" />', f'<OpenCon UId="{open_et}" />')
        return (u, "Q")

    def ton(self, db_name: str, member_name, src, pt_str: str, instance_scope: str = "GlobalVariable"):
        return self._timer("TON", db_name, member_name, src, pt_str, instance_scope=instance_scope)

    def tof(self, db_name: str, member_name, src, pt_str: str, instance_scope: str = "GlobalVariable"):
        return self._timer("TOF", db_name, member_name, src, pt_str, instance_scope=instance_scope)

    def render_compile_unit(self, id_gen) -> str:
        all_wires = []
        if self.power_targets:
            pw_uid = self.next_uid()
            lines = [f'    <Wire UId="{pw_uid}">', '      <Powerrail />']
            for puid, pin in self.power_targets:
                lines.append(f'      <NameCon UId="{puid}" Name="{pin}" />')
            lines.append('    </Wire>')
            all_wires.append("\n".join(lines))
        all_wires.extend(self.wires)

        cu_id = id_gen()
        c_id = id_gen(); ci_id = id_gen()
        t_id = id_gen(); ti_id = id_gen()
        parts_str = "\n".join(self.parts)
        wires_str = "\n".join(all_wires)
        ns = f"http://www.siemens.com/automation/Openness/SW/NetworkSource/FlgNet/{esc(self.flgnet_version)}"
        return (
            f'      <SW.Blocks.CompileUnit ID="{cu_id}" CompositionName="CompileUnits">\n'
            f'        <AttributeList>\n'
            f'          <NetworkSource><FlgNet xmlns="{ns}">\n'
            f'  <Parts>\n{parts_str}\n  </Parts>\n'
            f'  <Wires>\n{wires_str}\n  </Wires>\n'
            f'</FlgNet></NetworkSource>\n'
            f'          <ProgrammingLanguage>LAD</ProgrammingLanguage>\n'
            f'        </AttributeList>\n'
            f'        <ObjectList>\n'
            f'          <MultilingualText ID="{c_id}" CompositionName="Comment">\n'
            f'            <ObjectList>\n'
            f'              <MultilingualTextItem ID="{ci_id}" CompositionName="Items">\n'
            f'                <AttributeList>\n'
            f'                  <Culture>{esc(self.culture)}</Culture>\n'
            f'                  {f"<Text>{esc(self.comment)}</Text>" if self.comment else "<Text />"}\n'
            f'                </AttributeList>\n'
            f'              </MultilingualTextItem>\n'
            f'            </ObjectList>\n'
            f'          </MultilingualText>\n'
            f'          <MultilingualText ID="{t_id}" CompositionName="Title">\n'
            f'            <ObjectList>\n'
            f'              <MultilingualTextItem ID="{ti_id}" CompositionName="Items">\n'
            f'                <AttributeList>\n'
            f'                  <Culture>{esc(self.culture)}</Culture>\n'
            f'                  <Text>{esc(self.title)}</Text>\n'
            f'                </AttributeList>\n'
            f'              </MultilingualTextItem>\n'
            f'            </ObjectList>\n'
            f'          </MultilingualText>\n'
            f'        </ObjectList>\n'
            f'      </SW.Blocks.CompileUnit>'
        )


_AUTO = object()


def build_interface_xml(
    inputs=None,
    outputs=None,
    inouts=None,
    statics=None,
    temps=None,
    constants=None,
    ret_type=_AUTO,
    version: str = "v5",
) -> str:
    """Build TIA Portal block <Interface> Sections XML.

    Each section list contains (name, datatype) tuples.
    When ret_type is omitted, FCs (statics=None) default to 'Void' and FBs
    (statics provided) omit the Return section.
    """
    if ret_type is _AUTO:
        ret_type = "Void" if statics is None else None

    def _section(sec_name: str, members):
        if not members:
            return f'  <Section Name="{esc(sec_name)}" />'
        lines = [f'  <Section Name="{esc(sec_name)}">']
        for name, dtype in members:
            lines.append(f'    <Member Name="{esc(name)}" Datatype="{esc(dtype)}" />')
        lines.append('  </Section>')
        return "\n".join(lines)

    sections = [
        _section("Input", inputs),
        _section("Output", outputs),
        _section("InOut", inouts),
    ]
    if statics is not None:
        sections.append(_section("Static", statics))
    sections.append(_section("Temp", temps))
    sections.append(_section("Constant", constants))
    if ret_type is not None:
        sections.append(f'  <Section Name="Return">\n    <Member Name="Ret_Val" Datatype="{esc(ret_type)}" />\n  </Section>')

    body = "\n".join(sections)
    return (
        f'<Sections xmlns="http://www.siemens.com/automation/Openness/SW/Interface/{esc(version)}">\n'
        f'{body}\n'
        f'</Sections>'
    )


def _var_uid(net: NetworkBuilder, ref, scope: str = "GlobalVariable") -> int:
    """Resolve a variable reference: tuple -> global DB.Member, str -> global or local."""
    if isinstance(ref, (tuple, list)):
        return net.ident_global(*ref)
    if scope == "LocalVariable":
        return net.ident_local(ref)
    return net.ident_global(ref)


def build_anti_cascade_networks(
    db_name: str,
    step_member: str,
    prev_step_member: str,
    timer_member: str,
    temp_step_name: str = "CurrentStep",
    pt_str: str = "T#1200ms",
    culture: str = "en-US",
    flgnet_version: str = "v4",
) -> list:
    """Return the 3 strictly ordered LAD networks that prevent single-scan state cascading."""
    n1 = NetworkBuilder(
        "Snapshot current step",
        culture=culture,
        flgnet_version=flgnet_version,
        comment=f"Latch {db_name}.{step_member} into #{temp_step_name} so all step checks use the same scan snapshot.",
    )
    n1.move("PWR", n1.ident_global(db_name, step_member), n1.ident_local(temp_step_name))

    n2 = NetworkBuilder(
        "Step hold timer",
        culture=culture,
        flgnet_version=flgnet_version,
        comment=f"Run {db_name}.{timer_member} ({pt_str}) while #{temp_step_name} == {db_name}.{prev_step_member} and > 0; resets for 1 scan on change.",
    )
    eq_prev = n2.cmp("Eq", "Int", "PWR", n2.ident_local(temp_step_name), n2.ident_global(db_name, prev_step_member))
    gt_zero = n2.cmp("Gt", "Int", eq_prev, n2.ident_local(temp_step_name), n2.ident_const("Int", "0"))
    n2.ton(db_name, timer_member, gt_zero, pt_str)

    n3 = NetworkBuilder(
        "Save previous step",
        culture=culture,
        flgnet_version=flgnet_version,
        comment=f"Store #{temp_step_name} into {db_name}.{prev_step_member} for next scan's change detection.",
    )
    n3.move("PWR", n3.ident_local(temp_step_name), n3.ident_global(db_name, prev_step_member))

    return [n1, n2, n3]


def build_start_hold_stop_step(
    title: str,
    step_var,
    prev_step_var,
    next_step_var=None,
    cond_fn=None,
    reset_var=None,
    comment: str = "",
    culture: str = "en-US",
    flgnet_version: str = "v4",
    scope: str = "GlobalVariable",
) -> NetworkBuilder:
    """Build a classic Start-Hold-Stop (启保停) sequence step network.

    ((prev_step AND cond) OR step) AND NOT next_step AND NOT reset -> Coil(step).
    """
    net = NetworkBuilder(title, culture=culture, flgnet_version=flgnet_version, comment=comment)
    start_pin = net.contact("PWR", _var_uid(net, prev_step_var, scope))
    if cond_fn is not None:
        start_pin = cond_fn(net, start_pin)
    hold_pin = net.contact("PWR", _var_uid(net, step_var, scope))
    rung = net.or_gate(start_pin, hold_pin)
    if next_step_var is not None:
        rung = net.contact(rung, _var_uid(net, next_step_var, scope), negated=True)
    if reset_var is not None:
        rung = net.contact(rung, _var_uid(net, reset_var, scope), negated=True)
    net.coil("Coil", rung, _var_uid(net, step_var, scope))
    return net


def build_sr_step_transition(
    title: str,
    current_step_var,
    next_step_var,
    cond_fn=None,
    comment: str = "",
    culture: str = "en-US",
    flgnet_version: str = "v4",
    scope: str = "GlobalVariable",
) -> NetworkBuilder:
    """Build a classic Set/Reset (置位/复位) sequence transition network.

    current_step AND cond -> RCoil(current_step) || SCoil(next_step).
    """
    net = NetworkBuilder(title, culture=culture, flgnet_version=flgnet_version, comment=comment)
    rung = net.contact("PWR", _var_uid(net, current_step_var, scope))
    if cond_fn is not None:
        rung = cond_fn(net, rung)
    net.coil("RCoil", rung, _var_uid(net, current_step_var, scope))
    net.coil("SCoil", rung, _var_uid(net, next_step_var, scope))
    return net


def build_output_coil_network(
    title: str,
    out_var,
    active_steps: list,
    interlock_fn=None,
    comment: str = "",
    culture: str = "en-US",
    flgnet_version: str = "v4",
    scope: str = "GlobalVariable",
) -> NetworkBuilder:
    """Build a single-write output driver network (单一写点).

    (step_1 OR step_2 OR ...) AND interlock -> Coil(out_var).
    """
    if not active_steps:
        raise ValueError("active_steps must contain at least one step variable")
    net = NetworkBuilder(title, culture=culture, flgnet_version=flgnet_version, comment=comment)
    if len(active_steps) == 1:
        rung = net.contact("PWR", _var_uid(net, active_steps[0], scope))
    else:
        branches = [net.contact("PWR", _var_uid(net, s, scope)) for s in active_steps]
        rung = net.or_gate(*branches)
    if interlock_fn is not None:
        rung = interlock_fn(net, rung)
    net.coil("Coil", rung, _var_uid(net, out_var, "GlobalVariable"))
    return net


def render_text_preview(networks: list) -> str:
    """Render a human-readable summary of LAD networks for review before TIA import."""
    lines = []
    for idx, net in enumerate(networks, start=1):
        lines.append(f"Network {idx}: {net.title}")
        if net.comment:
            lines.append(f"  Comment: {net.comment}")
        part_names = []
        for p in net.parts:
            if '<Part Name="' in p:
                start = p.find('<Part Name="') + len('<Part Name="')
                end = p.find('"', start)
                if end > start:
                    part_names.append(p[start:end])
        if part_names:
            lines.append(f"  Parts:   {' -> '.join(part_names)}")
    return "\n".join(lines)


def validate_block_xml(xml_str: str) -> None:
    """Validate XML well-formedness, UId uniqueness, and wire target references."""
    root = ET.fromstring(xml_str)
    for elem in root.iter():
        if elem.tag.endswith("FlgNet"):
            seen = set()
            defined_nodes = set()
            wire_refs = []
            for child in elem.iter():
                uid = child.attrib.get("UId")
                if uid is None:
                    continue
                if child.tag.endswith("IdentCon") or child.tag.endswith("NameCon"):
                    wire_refs.append((child.tag, uid))
                    continue
                if child.tag.endswith("OpenCon"):
                    continue
                if uid in seen:
                    raise ValueError(f"Duplicate UId '{uid}' detected in FlgNet network")
                seen.add(uid)
                if child.tag.endswith("Access") or child.tag.endswith("Part"):
                    defined_nodes.add(uid)
            for ref_tag, ref_uid in wire_refs:
                if ref_uid not in defined_nodes:
                    short_tag = ref_tag.rsplit("}", 1)[-1]
                    raise ValueError(f"Dangling {short_tag} reference to undefined UId '{ref_uid}' in FlgNet network")


def _build_block_xml(
    block_tag: str,
    name: str,
    number: int,
    interface_xml: str,
    networks: list,
    culture: str = "en-US",
    engineering_version: str = "V18",
    validate: bool = True,
    auto_number: bool = True,
) -> str:
    id_counter = [0]

    def id_gen():
        id_counter[0] += 1
        return format(id_counter[0], 'X')

    cmt_id = id_gen(); cmt_i = id_gen()
    cu_xml = "\n".join(n.render_compile_unit(id_gen) for n in networks)
    ttl_id = id_gen(); ttl_i = id_gen()
    auto_num_str = "true" if auto_number else "false"

    xml_str = (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<Document>\n'
        f'  <Engineering version="{esc(engineering_version)}" />\n'
        f'  <{block_tag} ID="0">\n'
        '    <AttributeList>\n'
        f'      <AutoNumber>{auto_num_str}</AutoNumber>\n'
        '      <HeaderAuthor />\n'
        '      <HeaderFamily />\n'
        '      <HeaderName />\n'
        '      <HeaderVersion>0.1</HeaderVersion>\n'
        f'      <Interface>{interface_xml}</Interface>\n'
        '      <IsIECCheckEnabled>false</IsIECCheckEnabled>\n'
        '      <MemoryLayout>Optimized</MemoryLayout>\n'
        f'      <Name>{esc(name)}</Name>\n'
        '      <Namespace />\n'
        f'      <Number>{number}</Number>\n'
        '      <ProgrammingLanguage>LAD</ProgrammingLanguage>\n'
        '      <SetENOAutomatically>false</SetENOAutomatically>\n'
        '    </AttributeList>\n'
        '    <ObjectList>\n'
        f'      <MultilingualText ID="{cmt_id}" CompositionName="Comment">\n'
        '        <ObjectList>\n'
        f'          <MultilingualTextItem ID="{cmt_i}" CompositionName="Items">\n'
        '            <AttributeList>\n'
        f'              <Culture>{esc(culture)}</Culture>\n'
        '              <Text />\n'
        '            </AttributeList>\n'
        '          </MultilingualTextItem>\n'
        '        </ObjectList>\n'
        '      </MultilingualText>\n'
        f'{cu_xml}\n'
        f'      <MultilingualText ID="{ttl_id}" CompositionName="Title">\n'
        '        <ObjectList>\n'
        f'          <MultilingualTextItem ID="{ttl_i}" CompositionName="Items">\n'
        '            <AttributeList>\n'
        f'              <Culture>{esc(culture)}</Culture>\n'
        f'              <Text>{esc(name)}</Text>\n'
        '            </AttributeList>\n'
        '          </MultilingualTextItem>\n'
        '        </ObjectList>\n'
        '      </MultilingualText>\n'
        '    </ObjectList>\n'
        f'  </{block_tag}>\n'
        '</Document>\n'
    )
    if validate:
        validate_block_xml(xml_str)
    return xml_str


def build_fc_xml(
    name: str,
    number: int,
    interface_xml: str,
    networks: list,
    culture: str = "en-US",
    engineering_version: str = "V18",
    validate: bool = True,
    auto_number: bool = True,
) -> str:
    return _build_block_xml(
        "SW.Blocks.FC",
        name,
        number,
        interface_xml,
        networks,
        culture=culture,
        engineering_version=engineering_version,
        validate=validate,
        auto_number=auto_number,
    )


def build_fb_xml(
    name: str,
    number: int,
    interface_xml: str,
    networks: list,
    culture: str = "en-US",
    engineering_version: str = "V18",
    validate: bool = True,
    auto_number: bool = True,
) -> str:
    return _build_block_xml(
        "SW.Blocks.FB",
        name,
        number,
        interface_xml,
        networks,
        culture=culture,
        engineering_version=engineering_version,
        validate=validate,
        auto_number=auto_number,
    )
