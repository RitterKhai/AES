import re
import sys
from collections import Counter
from pathlib import Path


def bit_names(name, first, last):
    if first is None:
        return [name]
    a, b = int(first), int(last)
    step = -1 if a > b else 1
    return [f'{name}[{i}]' for i in range(a, b + step, step)]


def parse_verilog(text):
    text = re.sub(r'/\*[\s\S]*?\*/|//[^\n]*', '', text)
    # Structured ICC export escapes hierarchical separators inside identifiers.
    text = re.sub(r'\\[^\s(),;]+', lambda match: match[0].replace('\\', ''), text)
    modules = {}
    for module in re.finditer(r'^module\s+(\w+)\s*\(([^;]+)\)\s*;([\s\S]*?)^endmodule', text, re.M):
        name, header, body = module.groups()
        ports = [port.strip() for port in header.split(',')]
        declarations = {}
        instances = []
        for statement in body.split(';'):
            statement = statement.strip()
            if not statement:
                continue
            decl = re.fullmatch(r'(?:input|output|inout|wire)\s*(?:\[(-?\d+)\s*:\s*(-?\d+)\])?\s+([\w!$./,\[\]\s-]+)', statement)
            if decl:
                for net in decl[3].split(','):
                    net = net.strip()
                    declarations[net] = bit_names(net, decl[1], decl[2])
                continue
            cell = re.fullmatch(r'(\w+)\s+([\w!$./\[\]-]+)\s*\(([\s\S]*)\)', statement)
            if not cell:
                raise ValueError('Unsupported structural Verilog statement: ' + statement[:160])
            pins = list(re.finditer(r'\.(\w+)\s*\(([^()]*)\)', cell[3]))
            if re.sub(r'\.(\w+)\s*\(([^()]*)\)', '', cell[3]).strip(' \t\n,'):
                raise ValueError('Unparsed pin mapping: ' + cell[2])
            conns = {pin[1]: pin[2].strip() for pin in pins}
            if len(pins) != len(conns):
                raise ValueError('Duplicated named pin ' + cell[2])
            instances.append((cell[1], cell[2], conns))
        modules[name] = (ports, declarations, instances)
    if set(modules) != {'aes_top', 'aes_decrypt_128', 'aes_encrypt_128'}:
        raise ValueError('Unexpected module set in AES source netlist')
    return modules


def bind_expression(expr, declarations, mapping, scope):
    if expr.startswith('{') and expr.endswith('}'):
        parts = expr[1:-1].split(',')
    else:
        parts = [expr]
    expanded = []
    for part in parts:
        signal = re.sub(r'\s+', '', part)
        if not signal:
            continue
        if signal in declarations:
            names = declarations[signal]
        elif re.fullmatch(r'[\w!$./-]+\[-?\d+\]', signal) and signal.rsplit('[', 1)[0] in declarations:
            names = [signal]
        else:
            raise ValueError('Unsupported signal expression: ' + part)
        expanded.extend(mapping.get(bit, scope + bit) for bit in names)
    return expanded


def emit(module_name, scope, mapping, modules, lib, target, counts):
    _, declarations, instances = modules[module_name]
    for master, name, connection in instances:
        resolved = {port: bind_expression(expr, declarations, mapping, scope) for port, expr in connection.items()}
        full_name = scope + name
        if master in modules:
            child_ports, child_declarations, _ = modules[master]
            child = {}
            if set(child_ports) != set(connection):
                raise ValueError('Hierarchical port list differs for ' + name)
            for port in child_ports:
                bits = child_declarations[port]
                targets = resolved[port]
                if len(bits) != len(targets):
                    raise ValueError('Hierarchical width differs for ' + name + '/' + port)
                child.update(zip(bits, targets))
            emit(master, full_name + '/', child, modules, lib, target, counts)
            continue

        pins = lib[master]
        if set(connection) - set(pins):
            raise ValueError('Unknown pin on ' + full_name)
        nets = []
        for pin in pins:
            bus = resolved.get(pin)
            if pin in ('VDD', 'VSS') and not bus:
                nets.append(pin)
            elif not bus:
                nets.append('DANGLING/' + full_name + '/' + pin)
            elif len(bus) == 1:
                nets.append(bus[0])
            else:
                raise ValueError('Bus connected to leaf pin ' + full_name + '/' + pin)
        counts[master] += 1
        target.write(f'X{full_name} {" ".join(nets)} {master}\n')


def main():
    source, library, destination = map(Path, sys.argv[1:4])
    stream = sys.argv[4]
    def_path = Path(sys.argv[5])
    if not re.fullmatch(r'aes_top_g_\d{8}_\d{6}_\d+', stream):
        raise ValueError('Unexpected stream top')
    modules = parse_verilog(source.read_text())
    cdl = library.read_text()
    lib = {match[1]: match[2].split() for match in re.finditer(r'^\.SUBCKT\s+(\w+)([^\n]+)', cdl, re.M)}
    if not lib:
        raise ValueError('Missing library pin declarations')
    ports, declared, _ = modules['aes_top']
    top = [bit for name in ports for bit in declared[name]] + ['VDD', 'VSS']
    counts = Counter()
    with destination.open('w', encoding='ascii', newline='\n') as target:
        target.write('* AES standard-cell LVS reference derived from exported structural Verilog\n')
        for master, pins in lib.items():
            target.write(f'.SUBCKT {master} {" ".join(pins)}\n.ENDS {master}\n')
        target.write('.SUBCKT ' + stream + ' ' + ' '.join(top) + '\n')
        emit('aes_top', '', {}, modules, lib, target, counts)
        signal_cells = sum(counts.values())
        with def_path.open() as physical:
            for line in physical:
                if line.startswith('COMPONENTS '):
                    expected = int(line.split()[1])
                    break
            else:
                raise ValueError('Missing DEF component section')
            for line in physical:
                if line.startswith('END COMPONENTS'):
                    break
                filler = re.match(r'^\s*-\s+(\S+)\s+(FILLCELL_X\d+)\b', line)
                if filler:
                    cell_name, master = filler.groups()
                    if set(lib[master]) != {'VDD', 'VSS'}:
                        raise ValueError('Filler has unexpected pins: ' + master)
                    target.write(f'X{cell_name} {" ".join(lib[master])} {master}\n')
                    counts[master] += 1
        if sum(counts.values()) != expected:
            raise ValueError('Verilog plus DEF physical fillers do not account for every layout component')
        target.write('.ENDS ' + stream + '\n')
    print(f'Top {stream}, {signal_cells} source cells, {expected - signal_cells} DEF fillers, '
          f'{len(counts)} masters, {len(top)} ports')


if __name__ == '__main__':
    main()
