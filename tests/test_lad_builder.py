import sys
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))

from lad_builder import (  # noqa: E402
    NetworkBuilder,
    build_anti_cascade_networks,
    build_fb_xml,
    build_fc_xml,
    build_interface_xml,
    build_output_coil_network,
    build_sr_step_transition,
    build_start_hold_stop_step,
    render_text_preview,
    validate_block_xml,
)


class TestLadBuilder(unittest.TestCase):
    def test_anti_cascade_fc_xml(self):
        iface = build_interface_xml(temps=[("CurrentStep", "Int")])
        nets = build_anti_cascade_networks(
            db_name="StateDB",
            step_member="Step",
            prev_step_member="PrevStep",
            timer_member="StepTimer",
            temp_step_name="CurrentStep",
            pt_str="T#1500ms",
            culture="zh-CN",
            flgnet_version="v4",
        )
        self.assertEqual(len(nets), 3)

        xml_str = build_fc_xml(
            name="AutoSeq",
            number=10,
            interface_xml=iface,
            networks=nets,
            culture="zh-CN",
            engineering_version="V19",
        )
        root = ET.fromstring(xml_str)
        eng = root.find("Engineering")
        self.assertIsNotNone(eng)
        self.assertEqual(eng.attrib["version"], "V19")

        fc = root.find("SW.Blocks.FC")
        self.assertIsNotNone(fc)
        self.assertEqual(fc.findtext("AttributeList/Name"), "AutoSeq")
        self.assertEqual(fc.findtext("AttributeList/Number"), "10")
        self.assertIn("T#1500ms", xml_str)
        self.assertIn("zh-CN", xml_str)
        self.assertIn("FlgNet/v4", xml_str)
        self.assertIn('<Section Name="Return">', xml_str)
        self.assertIn("<AutoNumber>true</AutoNumber>", xml_str)

    def test_fb_xml_and_instructions(self):
        iface = build_interface_xml(
            inputs=[("Start", "Bool"), ("Stop", "Bool")],
            outputs=[("Run", "Bool")],
            statics=[("Tmr", "TON_TIME"), ("Latch", "Bool")],
        )
        net = NetworkBuilder("Motor control", culture="en-US")
        s_pin = net.contact("PWR", net.ident_local("Start"))
        r_pin = net.contact("PWR", net.ident_local("Stop"), negated=True)
        q_sr = net.sr(s_pin, r_pin, net.ident_local("Latch"))
        q_tmr = net.ton("Tmr", None, q_sr, "T#500ms", instance_scope="LocalVariable")
        net.coil("Coil", q_tmr, net.ident_local("Run"))

        net_math = NetworkBuilder("Math ops", culture="en-US")
        p1 = net_math.mul("Int", "PWR", net_math.ident_const("Int", "2"), net_math.ident_const("Int", "3"), net_math.ident_global("DB", "Prod"), disable_eno=False)
        net_math.div("Int", p1, net_math.ident_global("DB", "Prod"), net_math.ident_const("Int", "2"), net_math.ident_global("DB", "Quot"))

        xml_str = build_fb_xml(
            name="MotorFB",
            number=1,
            interface_xml=iface,
            networks=[net, net_math],
            culture="en-US",
            engineering_version="V20",
            auto_number=False,
        )
        root = ET.fromstring(xml_str)
        self.assertIsNotNone(root.find("SW.Blocks.FB"))
        self.assertIn('Scope="LocalVariable"', xml_str)
        self.assertIn('Name="Sr"', xml_str)
        self.assertIn('Name="Mul"', xml_str)
        self.assertIn('Name="Div"', xml_str)
        self.assertNotIn('<Section Name="Return">', xml_str)
        self.assertIn("<AutoNumber>false</AutoNumber>", xml_str)

    def test_validate_detects_duplicate_uid(self):
        bad_xml = (
            '<Document><FlgNet xmlns="http://example.com">'
            '<Parts><Part Name="Contact" UId="21" /><Part Name="Coil" UId="21" /></Parts>'
            '</FlgNet></Document>'
        )
        with self.assertRaises(ValueError):
            validate_block_xml(bad_xml)

    def test_validate_detects_dangling_uid(self):
        bad_xml = (
            '<Document><FlgNet xmlns="http://example.com">'
            '<Parts><Part Name="Contact" UId="21" /></Parts>'
            '<Wires><Wire UId="22"><IdentCon UId="99" /><NameCon UId="21" Name="operand" /></Wire></Wires>'
            '</FlgNet></Document>'
        )
        with self.assertRaisesRegex(ValueError, "99"):
            validate_block_xml(bad_xml)

    def test_or_gate_rs_and_tof(self):
        iface = build_interface_xml(temps=[("Out", "Bool")])
        net = NetworkBuilder("Logic", culture="en-US")
        a = net.contact("PWR", net.ident_global("I_A"))
        b = net.contact("PWR", net.ident_global("I_B"))
        o = net.or_gate(a, b)
        r = net.rs(o, "PWR", net.ident_global("DB", "Hold"))
        t = net.tof("DB", "OffDelay", r, "T#2s")
        net.coil("Coil", t, net.ident_local("Out"))

        xml_str = build_fc_xml("LogicFC", 2, iface, [net])
        self.assertIn('Name="Rs"', xml_str)
        self.assertIn('Name="TOF"', xml_str)

    def test_start_hold_stop_and_output_coil(self):
        iface = build_interface_xml()
        n_step = build_start_hold_stop_step(
            title="Step 1: Feed pallet",
            step_var=("SeqDB", "Step1"),
            prev_step_var=("SeqDB", "Step0"),
            next_step_var=("SeqDB", "Step2"),
            cond_fn=lambda net, pin: net.contact(pin, net.ident_global("Sensor_Entry")),
            reset_var="EStop_Active",
            comment="Hold Step1 until Step2 starts or E-Stop triggers.",
        )
        n_out = build_output_coil_network(
            title="Output: Conveyor Run",
            out_var="Q_Conveyor",
            active_steps=[("SeqDB", "Step1"), ("SeqDB", "Step2")],
            interlock_fn=lambda net, pin: net.contact(pin, net.ident_global("EStop_OK")),
            comment="Single-write driver for entry conveyor.",
        )
        xml_str = build_fc_xml("SeqSHS", 3, iface, [n_step, n_out])
        self.assertIn("Hold Step1 until Step2 starts or E-Stop triggers.", xml_str)
        self.assertIn("Single-write driver for entry conveyor.", xml_str)
        self.assertIn('Name="O"', xml_str)
        self.assertIn('Name="Coil"', xml_str)

    def test_sr_transition_and_preview(self):
        iface = build_interface_xml()
        n_tr = build_sr_step_transition(
            title="Step 10 -> 20: Wait part",
            current_step_var=("SeqDB", "S10"),
            next_step_var=("SeqDB", "S20"),
            cond_fn=lambda net, pin: net.contact(pin, net.ident_global("PartAtStation")),
            comment="Reset S10 and set S20 when part arrives.",
        )
        xml_str = build_fc_xml("SeqSR", 4, iface, [n_tr])
        self.assertIn('Name="RCoil"', xml_str)
        self.assertIn('Name="SCoil"', xml_str)

        preview = render_text_preview([n_tr])
        self.assertIn("Network 1: Step 10 -> 20: Wait part", preview)
        self.assertIn("Reset S10 and set S20 when part arrives.", preview)
        self.assertIn("RCoil", preview)
        self.assertIn("SCoil", preview)


if __name__ == "__main__":
    unittest.main()
