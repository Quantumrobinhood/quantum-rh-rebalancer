// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Test} from "forge-std/Test.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Deploy} from "../script/Deploy.s.sol";
import {QuantumRebalancerVault} from "../src/QuantumRebalancerVault.sol";
import {ChainlinkPriceOracle} from "../src/oracle/ChainlinkPriceOracle.sol";
import {UniswapV3SwapAdapter} from "../src/adapters/UniswapV3SwapAdapter.sol";
import {ISwapRouter02} from "../src/interfaces/IUniswapV3.sol";
import {MockERC20} from "../src/mocks/MockERC20.sol";
import {MockSwapRouter02, MockUniswapV3Factory} from "./UniswapV3SwapAdapter.t.sol";

contract DeployTest is Test {
    string internal constant ANVIL_KEY = "0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80";

    function setUp() public {
        vm.setEnv("PRIVATE_KEY", ANVIL_KEY);
        vm.setEnv("KEEPER_ADDRESS", "0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266");
    }

    function test_MockDeployWhenQuoteTokenEmpty() public {
        vm.setEnv("QUOTE_TOKEN", "0x0000000000000000000000000000000000000000");
        vm.setEnv("SWAP_ADAPTER", "0x0000000000000000000000000000000000000000");
        vm.setEnv("PRICE_ORACLE", "0x0000000000000000000000000000000000000000");
        vm.setEnv("NVDA_TOKEN", "0x0000000000000000000000000000000000000000");
        vm.setEnv("AAPL_TOKEN", "0x0000000000000000000000000000000000000000");
        vm.setEnv("MSFT_TOKEN", "0x0000000000000000000000000000000000000000");
        vm.setEnv("GOOGL_TOKEN", "0x0000000000000000000000000000000000000000");
        vm.setEnv("SPY_TOKEN", "0x0000000000000000000000000000000000000000");

        Deploy deployer = new Deploy();
        deployer.run();

        address broadcaster = 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266;
        address vaultAddr;
        for (uint64 nonce = 0; nonce < 32; ++nonce) {
            address candidate = vm.computeCreateAddress(broadcaster, nonce);
            if (candidate.code.length == 0) continue;
            try QuantumRebalancerVault(candidate).basketLength() returns (uint256 length) {
                if (length == 5) vaultAddr = candidate;
            } catch {}
        }
        require(vaultAddr != address(0), "mock vault not deployed");
        assertEq(QuantumRebalancerVault(vaultAddr).basketLength(), 5);
    }

    function test_MainnetDeployWiresOracleAdapterVaultAndBasket() public {
        MockERC20 usdg = new MockERC20("Global Dollar", "USDG", 6);
        MockERC20 nvda = new MockERC20("NVIDIA", "NVDA", 18);
        MockERC20 aapl = new MockERC20("Apple", "AAPL", 18);
        MockERC20 msft = new MockERC20("Microsoft", "MSFT", 18);
        MockERC20 googl = new MockERC20("Alphabet", "GOOGL", 18);
        MockERC20 spy = new MockERC20("SPY", "SPY", 18);

        MockUniswapV3Factory factory = new MockUniswapV3Factory();
        MockSwapRouter02 router = new MockSwapRouter02(address(factory));

        vm.setEnv("QUOTE_TOKEN", vm.toString(address(usdg)));
        vm.setEnv("SWAP_ADAPTER", "0x0000000000000000000000000000000000000000");
        vm.setEnv("PRICE_ORACLE", "0x0000000000000000000000000000000000000000");
        vm.setEnv("SWAP_ROUTER", vm.toString(address(router)));
        vm.setEnv("NVDA_TOKEN", vm.toString(address(nvda)));
        vm.setEnv("AAPL_TOKEN", vm.toString(address(aapl)));
        vm.setEnv("MSFT_TOKEN", vm.toString(address(msft)));
        vm.setEnv("GOOGL_TOKEN", vm.toString(address(googl)));
        vm.setEnv("SPY_TOKEN", vm.toString(address(spy)));
        vm.setEnv("NVDA_FEED", "0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15");
        vm.setEnv("AAPL_FEED", "0x6B22A786bAa607d76728168703a39Ea9C99f2cD0");
        vm.setEnv("MSFT_FEED", "0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E");
        vm.setEnv("GOOGL_FEED", "0xF6f373a037c30F0e5010d854385cA89185AE638b");
        vm.setEnv("SPY_FEED", "0x319724394D3A0e3669269846abE664Cd621f9f6A");
        vm.setEnv("NVDA_FEE", "500");
        vm.setEnv("AAPL_FEE", "500");
        vm.setEnv("MSFT_FEE", "3000");
        vm.setEnv("GOOGL_FEE", "500");
        vm.setEnv("SPY_FEE", "500");

        Deploy deployer = new Deploy();
        deployer.run();

        // The script logs addresses; recover them from the deployer's CREATE sequence by scanning.
        // Instead, read the latest vault via known nonce is brittle, so inspect adapter/oracle through events is skipped.
        // Re-run getters by locating contracts with vm.getRecordedLogs is unnecessary: assert via codehash scan.
        _assertMainnetStack(address(usdg), address(nvda), address(msft), address(router));
    }

    function _assertMainnetStack(address usdg, address nvda, address msft, address router) internal view {
        // Walk a generous nonce window from the default sender used by forge script broadcasts.
        address broadcaster = 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266;
        address vaultAddr;
        address adapterAddr;
        address oracleAddr;
        for (uint64 nonce = 0; nonce < 32; ++nonce) {
            address candidate = vm.computeCreateAddress(broadcaster, nonce);
            if (candidate.code.length == 0) continue;
            try QuantumRebalancerVault(candidate).keeper() returns (address keeper_) {
                if (keeper_ != address(0) && QuantumRebalancerVault(candidate).asset() == usdg) {
                    vaultAddr = candidate;
                }
            } catch {}
            try UniswapV3SwapAdapter(candidate).swapRouter() returns (ISwapRouter02 swapRouter) {
                if (address(swapRouter) == router) adapterAddr = candidate;
            } catch {}
            try ChainlinkPriceOracle(candidate).QUOTE_PRICE() returns (uint256 quotePrice) {
                if (quotePrice == 1e8 && ChainlinkPriceOracle(candidate).quoteToken() == usdg) {
                    oracleAddr = candidate;
                }
            } catch {}
        }

        require(vaultAddr != address(0), "vault not deployed");
        require(adapterAddr != address(0), "adapter not deployed");
        require(oracleAddr != address(0), "oracle not deployed");

        QuantumRebalancerVault vault = QuantumRebalancerVault(vaultAddr);
        UniswapV3SwapAdapter adapter = UniswapV3SwapAdapter(adapterAddr);
        ChainlinkPriceOracle oracle = ChainlinkPriceOracle(oracleAddr);

        assertEq(address(vault.swapAdapter()), adapterAddr);
        assertEq(address(vault.priceOracle()), oracleAddr);
        assertEq(vault.basketLength(), 5);
        assertTrue(adapter.authorizedCallers(vaultAddr));
        assertEq(adapter.feeOf(usdg, nvda), 500);
        assertEq(adapter.feeOf(nvda, usdg), 500);
        assertEq(adapter.feeOf(usdg, msft), 3000);
        assertEq(adapter.feeOf(msft, usdg), 3000);
        assertEq(oracle.feeds(nvda), 0x379EC4f7C378F34a1B47E4F3cbeBCbAC3E8E9F15);
        assertEq(oracle.feeds(msft), 0x45C3C877C15E6BA2EBB19eA114Ea508d14C1Af2E);
    }
}
