from __future__ import print_function

import re
import sys


def module_instances(module_name, instance_name):
    module_body = modules[module_name]
    pattern = (r'^\s*(\S+)\s+' + re.escape(instance_name) +
               r'\s*\(([\s\S]*?)\)\s*;')
    return re.search(pattern, module_body, re.M)


path, netlist_path = sys.argv[1:]
with open(path) as report:
    lvs = report.read()
for metric in ('SHORT Nets', 'OPEN Nets', 'Floating Nets', 'Electrical Equivalent Error', 'Must Joint Error'):
    matches = re.findall(r'^\*\* Total ' + re.escape(metric) + r' are (\d+)\.$', lvs, re.M)
    if matches != ['0']:
        sys.exit('Invalid or nonzero LVS metric: ' + metric)

with open(netlist_path) as source:
    verilog = source.read()
modules = dict(re.findall(r'^module\s+(\S+)\s*\([\s\S]*?;([\s\S]*?)^endmodule\b', verilog, re.M))

outputs = []
limited = False
for line in lvs.splitlines():
    if not line.startswith('ERROR'):
        continue
    if 'more errors than default Max Error Number' in line:
        limited = True
        continue
    match = re.match(r"ERROR\s*:\s*OUTPUT PortInst\s+(\S+)\s+(Q|QN) doesn't connect to any net\.$", line)
    if not match:
        sys.exit('Unexpected LVS error: ' + line)
    instance_name, port = match.groups()
    levels = instance_name.split('/')
    current_module = 'aes_top'
    for level in levels[:-1]:
        parent = module_instances(current_module, level)
        if not parent:
            sys.exit('Unknown hierarchy: ' + instance_name)
        current_module = parent.group(1)
    inst = module_instances(current_module, levels[-1])
    if not inst:
        sys.exit('Unknown cell: ' + instance_name)
    actual = re.search(r'\.' + port + r'\s*\(\s*([^)]*?)\s*\)', inst.group(2))
    if actual and actual.group(1):
        stub = actual.group(1)
        if (not re.match(r'^SYNOPSYS_UNCONNECTED_\d+$', stub) or
                len(re.findall(r'\b' + re.escape(stub) + r'\b', modules[current_module])) != 2):
            sys.exit('Output is connected in exported netlist: ' + instance_name + '/' + port)
    outputs.append(instance_name + '/' + port)

print('LVS shorts=0 opens=0 floating nets=0')
print('Exported unused outputs confirmed among printed diagnostics: ' + str(len(outputs)))
print('ICC print limit reached: ' + ('yes' if limited else 'no'))
for output in outputs:
    print(output)
