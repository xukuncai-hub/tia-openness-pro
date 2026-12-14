"""Reusable TIA Portal V18+ LAD (FlgNet/v4) XML builder for Openness import."""

import xml.sax.saxutils as sax


def esc(s: str) -> str:
    return sax.escape(str(s), {'"': '&quot;'})


class NetworkBuilder:
    def __init__(self, title: str, culture: str = "en-US"):
        self.title = title
        self.culture = culture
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

    def ton(self, db_name: str, member_name: str, src, pt_str: str):
        u = self.next_uid()
        inst_uid = self.next_uid()
        self.parts.append(
            f'    <Part Name="TON" Version="1.0" UId="{u}">\n'
            f'      <Instance Scope="GlobalVariable" UId="{inst_uid}">\n'
            f'        <Component Name="{esc(db_name)}" />\n'
            f'        <Component Name="{esc(member_name)}" />\n'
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
        return (
            f'      <SW.Blocks.CompileUnit ID="{cu_id}" CompositionName="CompileUnits">\n'
            f'        <AttributeList>\n'
            f'          <NetworkSource><FlgNet xmlns="http://www.siemens.com/automation/Openness/SW/NetworkSource/FlgNet/v4">\n'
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
            f'                  <Text />\n'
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


def build_fc_xml(name: str, number: int, interface_xml: str, networks: list, culture: str = "en-US") -> str:
    id_counter = [0]
    def id_gen():
        id_counter[0] += 1
        return format(id_counter[0], 'X')

    cmt_id = id_gen(); cmt_i = id_gen()
    cu_xml = "\n".join(n.render_compile_unit(id_gen) for n in networks)
    ttl_id = id_gen(); ttl_i = id_gen()

    return (
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<Document>\n'
        '  <Engineering version="V18" />\n'
        '  <SW.Blocks.FC ID="0">\n'
        '    <AttributeList>\n'
        '      <AutoNumber>true</AutoNumber>\n'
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
        '  </SW.Blocks.FC>\n'
        '</Document>\n'
    )
